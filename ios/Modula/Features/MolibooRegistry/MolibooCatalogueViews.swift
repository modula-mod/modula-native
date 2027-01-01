import SwiftUI

// MOL-03D: registry-driven collection browser and character detail for all 115 Moliboos.
// Thumbnails are static (`.still`) figures in a lazy grid; only the detail screen mounts an animated renderer,
// and `MolibooActiveRendererBudget` keeps at most one animated figure live at a time.

@MainActor
enum MolibooCatalogueQuery {
    /// Pure filter used by the browser and tests: family (nil = all) and a case-insensitive search over
    /// name, number, title, traits and family name.
    static func filter(_ characters: [MolibooRegistryCharacter], family: String?, search: String, families: [MolibooRegistryFamily]) -> [MolibooRegistryCharacter] {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let names = Dictionary(uniqueKeysWithValues: families.map { ($0.id, $0.name.lowercased()) })
        return characters.filter { c in
            if let family, c.familyId != family { return false }
            guard !q.isEmpty else { return true }
            if c.name.lowercased().contains(q) || c.title.lowercased().contains(q) || c.catalogueNumber.contains(q) || String(c.number) == q { return true }
            if c.traits.contains(where: { $0.lowercased().contains(q) }) { return true }
            return names[c.familyId]?.contains(q) ?? false
        }
    }
}

struct MolibooCollectionBrowser: View {
    var onSelect: (ModulaMascotKind) -> Void = { _ in }
    @State private var family: String?
    @State private var search = ""
    private let registry = MolibooRegistryStore.bundled

    var body: some View {
        let families = registry?.families.filter { $0.series == 1 } ?? []
        // Citizens v1: only the released roster, the same 115 the
        // districts open. Draft Series 2 rows have code figures, but
        // their districts are not open and they are not shown here.
        let roster = (registry?.characters ?? []).filter { $0.availability == "released" && $0.kind != nil }
        let shown = MolibooCatalogueQuery.filter(roster, family: family, search: search, families: families)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ScrollView(.horizontal, showsIndicators: false) {
                    ModulaGlassGroup(spacing: 8) {
                        HStack(spacing: ModulaSpacing.xs) {
                            chip("All", selected: family == nil) { family = nil }
                            ForEach(families) { f in chip(f.label, selected: family == f.id) { family = f.id } }
                        }
                        .padding(.horizontal, ModulaSpacing.md)
                    }
                }
                .modulaHorizontalRail()
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(shown.count) of \(roster.count) characters")
                        .font(.subheadline.weight(.semibold))
                    Text("The built-in roster. Your bonded Moliboo is not a catalogue item — its certificate lives in Studio.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, ModulaSpacing.md)
                .accessibilityIdentifier("moliboo.collection.count")
                if shown.isEmpty {
                    ContentUnavailableView {
                        Label("No Moliboos match", systemImage: "magnifyingglass")
                    } description: {
                        Text("Try another name, number or family.")
                    } actions: {
                        Button("Show everyone") { search = ""; family = nil }
                            .buttonStyle(.modulaSecondary)
                    }
                    .accessibilityIdentifier("moliboo.collection.empty")
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: ModulaSpacing.gutter)], spacing: ModulaSpacing.gutter) {
                    ForEach(shown) { c in
                        if let kind = c.kind {
                            Button { onSelect(kind) } label: { tile(c, kind: kind) }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("moliboo.collection.\(c.key)")
                        }
                    }
                }
                .padding(.horizontal, ModulaSpacing.md)
            }
            .padding(.vertical, ModulaSpacing.sm)
        }
        .searchable(text: $search, prompt: "Search Moliboos")
        .navigationTitle("Moliboos")
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.subheadline.weight(.semibold))
                .padding(.horizontal, 14).padding(.vertical, ModulaSpacing.xs)
        }
        .buttonStyle(.plain)
        .modulaGlass(in: Capsule(), interactive: true, tint: selected ? Color.accentColor.opacity(0.35) : nil)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func tile(_ c: MolibooRegistryCharacter, kind: ModulaMascotKind) -> some View {
        VStack(spacing: ModulaSpacing.xxs) {
            ModulaMascotFigure(kind: kind, pose: .still(), size: 34)
                .frame(width: 72, height: 66)
            Text(c.name).font(.caption.weight(.bold))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Text("#\(c.catalogueNumber)").font(.caption2.monospaced())
                .foregroundStyle(.secondary)
        }
        .padding(ModulaSpacing.xs)
        .frame(maxWidth: .infinity)
        .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous), interactive: true)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(c.name), number \(c.number). Meet. Preview only, not your Moliboo")
    }
}

/// A citizen, met read-only. Registry truth only — name, number,
/// title, traits, district, signature, expressions — drawn as
/// themselves, never dressed in anyone's outfit. No rarity, price,
/// ownership or download word: none of those records exists.
struct MolibooCharacterDetailView: View {
    let kind: ModulaMascotKind
    @State private var lastReaction: String?
    @State private var stickerNote: String?

    var body: some View {
        // Fail closed: a draft citizen's district is not open, so no
        // door — districts, Studio, settings or a debug route — can
        // present them as someone to meet yet.
        if let c = kind.registryEntry, c.availability == "released" {
            ScrollView {
                VStack(spacing: 18) {
                    MolibooAnimatedFigure(kind: kind, size: 120, outfit: .empty) { lastReaction = $0 }
                        .frame(height: 240)
                    VStack(spacing: ModulaSpacing.xxs) {
                        Text(c.name).font(.system(.title2, design: .rounded).weight(.heavy))
                        Text("#\(c.catalogueNumber) · \(familyName(c)) · \(c.title)")
                            .font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                    if let district = MolibooDistricts.district(for: c), district.isOpen {
                        NavigationLink {
                            MolibooDistrictView(district: district)
                        } label: {
                            HStack(spacing: ModulaSpacing.xs) {
                                Circle().fill(MolibooDistrictStyle.accent(district)).frame(width: 12, height: 12)
                                Text("Lives in \(district.title)").font(.subheadline.weight(.semibold))
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                            }
                            .padding(14)
                            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                            .contentShape(RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.primary)
                        .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous), interactive: true)
                        .accessibilityIdentifier("moliboo.detail.district.\(district.id)")
                    }
                    if !c.traits.isEmpty {
                        section("Traits") {
                            Text(c.traits.joined(separator: " · ")).font(.body)
                        }
                    }
                    section("Personality") {
                        if !c.personality.archetype.isEmpty {
                            Text(c.personality.archetype).font(.subheadline.weight(.semibold))
                        }
                        Text(c.personality.description).font(.body)
                        meter("Energy", c.personality.energy)
                        meter("Curiosity", c.personality.curiosity)
                        meter("Sociability", c.personality.sociability)
                    }
                    if let sig = c.signature {
                        section("Signature move") {
                            Text(sig.line ?? sig.id ?? "").font(.body.italic())
                            if let lastReaction { Text("Last reaction: \(lastReaction)").font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                    section("Expressions") {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(c.expressions, id: \.self) { e in
                                    VStack(spacing: ModulaSpacing.hairline) {
                                        ModulaMascotFigure(kind: kind, pose: e.stillPose, size: 26).frame(width: 56, height: 52)
                                        Text(e.title).font(.caption2)
                                    }
                                    .accessibilityElement(children: .ignore)
                                    .accessibilityLabel(e.title)
                                }
                            }
                        }
                        .modulaHorizontalRail()
                    }
                    stickers(c)
                    neighbours(c)
                    Text(c.wearable
                         ? "A citizen of the World, the same for everyone. Meeting them changes nothing about your Moliboo."
                         : "A Legend wears its own look. Meeting them changes nothing about your Moliboo.")
                        .font(.caption).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(ModulaSpacing.md)
            }
            .navigationTitle(c.name)
            .accessibilityIdentifier("moliboo.detail.\(c.key)")
        } else {
            ContentUnavailableView("Not yet available", systemImage: "sparkles")
        }
    }

    /// This citizen's own sticker set, drawn from their built-in
    /// figure on this iPhone. Released citizens only, by the same
    /// fail-closed door as the detail itself; copying a sticker
    /// owns, unlocks and changes nothing.
    private func stickers(_ c: MolibooRegistryCharacter) -> some View {
        section("Stickers") {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 10) {
                    ForEach(MolibooStickerExpression.all) { e in
                        Button {
                            let copied = MolibooStickerExpression.copy(kind: kind, e)
                            HapticEngine.shared.play(copied ? .success : .failure)
                            stickerNote = copied ? "\(c.name) · \(e.label) copied" : "Couldn't make that sticker"
                        } label: {
                            VStack(spacing: ModulaSpacing.hairline) {
                                MolibooStickerArt(kind: kind, expression: e, size: 76)
                                Text(e.label).font(.caption2).foregroundStyle(.primary)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(c.name) \(e.label) sticker")
                        .accessibilityIdentifier("moliboo.detail.sticker.\(e.id)")
                    }
                }
            }
            .modulaHorizontalRail()
            Text(stickerNote ?? "Tap a sticker to copy it, then paste it in any chat.")
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Who lives nearest, in the same open district. A place fact
    /// from the registry, not a host, mentor, story or Specialist.
    @ViewBuilder private func neighbours(_ c: MolibooRegistryCharacter) -> some View {
        let near = MolibooDistricts.neighbours(of: c, in: MolibooDistricts.all())
        if !near.isEmpty {
            section("Neighbours") {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 10) {
                        ForEach(near) { other in
                            if let otherKind = other.kind {
                                NavigationLink {
                                    MolibooCharacterDetailView(kind: otherKind)
                                } label: {
                                    VStack(spacing: ModulaSpacing.hairline) {
                                        MolibooCitizenThumb(citizen: other, size: 64)
                                        Text(other.name).font(.caption.weight(.semibold))
                                            .multilineTextAlignment(.center)
                                        Text("#\(other.catalogueNumber)")
                                            .font(.caption2.monospaced()).foregroundStyle(.secondary)
                                    }
                                    .frame(width: 84)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .foregroundStyle(.primary)
                                .accessibilityLabel("\(other.name), number \(other.number). Meet. Preview only")
                                .accessibilityIdentifier("moliboo.detail.neighbour.\(other.key)")
                            }
                        }
                    }
                }
                .modulaHorizontalRail()
            }
        }
    }

    private func familyName(_ c: MolibooRegistryCharacter) -> String {
        MolibooRegistryStore.bundled?.families.first { $0.id == c.familyId }?.name ?? c.familyId
    }

    private func section<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
            Text(title).font(.headline)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous), interactive: false)
    }

    private func meter(_ title: String, _ value: Double) -> some View {
        let clamped = min(max(value, 0), 1)
        let pct = Int((clamped * 100).rounded())
        let gradientColors: [Color] = switch title {
        case "Energy": [Color(red: 1.0, green: 0.58, blue: 0.24), Color(red: 0.98, green: 0.78, blue: 0.28)]
        case "Curiosity": [Color(red: 0.34, green: 0.64, blue: 0.98), Color(red: 0.56, green: 0.44, blue: 0.98)]
        default: [Color(red: 0.96, green: 0.42, blue: 0.64), Color(red: 0.98, green: 0.62, blue: 0.44)]
        }
        return HStack(spacing: 12) {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .frame(width: 92, alignment: .leading)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.primary.opacity(0.10))
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: gradientColors,
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: max(8, geo.size.width * clamped))
                }
            }
            .frame(height: 9)
            Text("\(pct)%")
                .font(.caption.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 36, alignment: .trailing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue("\(pct) percent")
    }
}

/// Entry row for the Studio: opens the full 115-character collection in its own navigation stack, with a
/// character detail screen per Moliboo. Debug builds can open it directly with `-MOL03Collection` and push a detail
/// with `-MOL03Detail <key>` (simulator acceptance).
struct MolibooCollectionEntry: View {
    static let fitLabRoute = "__mol03.fitlab"
    @State private var shown = false
    @State private var path: [String] = []

    var body: some View {
        Button { shown = true } label: {
            HStack(spacing: ModulaSpacing.sm) {
                HStack(spacing: -10) {
                    ForEach([ModulaMascotKind.pip, .somna, .eclipa], id: \.self) { k in
                        ModulaMascotFigure(kind: k, pose: .still(), size: 16).frame(width: 34, height: 32)
                    }
                }
                VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                    Text("All Moliboos").font(.subheadline.weight(.semibold))
                    Text("\(MolibooDistricts.all().reduce(0) { $0 + $1.visibleCitizens.count }) citizens to meet · personalities and moves")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.secondary)
            }
            .padding(ModulaSpacing.sm)
            .frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous), interactive: true)
        .accessibilityIdentifier("moliboo.collection.entry")
        .sheet(isPresented: $shown) {
            Group {
                ModulaSheet(sizing: .full) {
                    NavigationStack(path: $path) {
                        MolibooCollectionBrowser { kind in path.append(kind.rawValue) }
                            .navigationDestination(for: String.self) { key in
                                #if DEBUG
                                if key == Self.fitLabRoute { MolibooFitLabView() }
                                #endif
                                if let kind = ModulaMascotKind(rawValue: key) { MolibooCharacterDetailView(kind: kind) }
                            }
                            .toolbar {
                                ToolbarItem(placement: .confirmationAction) { Button("Done") { shown = false } }
                                #if DEBUG
                                ToolbarItem(placement: .topBarLeading) {
                                    Button("Fit lab") { path.append(Self.fitLabRoute) }.accessibilityIdentifier("moliboo.fitlab")
                                }
                                #endif
                            }
                    }
                }
            }
            .modulaSheetStyle()
        }
        .onAppear {
            #if DEBUG
            let args = ProcessInfo.processInfo.arguments
            if args.contains("-MOL03Collection") { shown = true }
            if args.contains("-MOL03FitLab") { shown = true; path = [Self.fitLabRoute] }
            if let i = args.firstIndex(of: "-MOL03Detail"), i + 1 < args.count { shown = true; path = [args[i + 1]] }
            #endif
        }
    }
}
