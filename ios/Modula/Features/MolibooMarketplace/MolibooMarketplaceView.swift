import SwiftUI
import UIKit

// Series 2 marketplace. The local registry preserves identities and the painted 2D presentation;
// GreenField supplies signed package discovery plus server-authoritative ownership/equipped state.

enum MolibooMarketplaceTab: String, CaseIterable, Identifiable, Sendable {
    case discover, families, stickers, marketplace
    var id: String { rawValue }
    var title: String {
        switch self {
        case .discover: "Discover"
        case .families: "Families"
        case .stickers: "Stickers"
        case .marketplace: "Marketplace"
        }
    }
}

/// Stable Series 2 presentation facts. Installation and ownership state comes from GreenField.
enum MolibooMarketplaceFacts {
    static let purchaseTitle = "Install signed pack"
    static let purchaseReason = "Owned Moliboos install from GreenField as signed, data-only 2D content packs."
    static let stickersReason = "Sprout and Series sticker packs are discovered through GreenField; verified local art remains available offline."
    static let extrasReason = "Ownership is verified by GreenField. Installing a pack never grants ownership."

    static func drafts(in registry: MolibooCharacterRegistry) -> [MolibooRegistryCharacter] {
        registry.characters.filter { $0.availability == "draft" && !$0.purchasable }
    }

    static func families(in registry: MolibooCharacterRegistry) -> [MolibooRegistryFamily] {
        registry.families.filter { $0.series == 2 && $0.availability == "draft" }
    }

    @MainActor static func showing(_ characters: [MolibooRegistryCharacter], family: String?, search: String, families: [MolibooRegistryFamily]) -> [MolibooRegistryCharacter] {
        MolibooCatalogueQuery.filter(characters, family: family, search: search, families: families)
    }
}

struct MolibooMarketplaceEntry: View {
    @State private var shown = false
    private var draftCount: Int {
        MolibooRegistryStore.bundled.map { MolibooMarketplaceFacts.drafts(in: $0).count } ?? 0
    }

    var body: some View {
        Button { shown = true } label: {
            HStack(spacing: ModulaSpacing.sm) {
                Image(systemName: "storefront.fill")
                    .font(.title3)
                    .foregroundStyle(Color(red: 0.21, green: 0.61, blue: 0.67))
                    .frame(width: 44, height: 44)
                    .background(Color(red: 0.21, green: 0.61, blue: 0.67).opacity(0.14), in: Circle())
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                    Text("Marketplace").font(.subheadline.weight(.semibold))
                    // Drafts are a preview, not a shelf: the old line
                    // promised signed packs whether or not any were
                    // published. The marketplace itself reports the
                    // live catalogue state.
                    Text("\(draftCount) Series 2 characters · preview and published packs")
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
        .accessibilityIdentifier("moliboo.marketplace.entry")
        .sheet(isPresented: $shown) {
            Group {
                ModulaSheet(sizing: .full) {
                    MolibooMarketplaceView()
                }
            }
            .modulaSheetStyle()
        }
    }
}

struct MolibooMarketplaceView: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var tab: MolibooMarketplaceTab = .discover
    @State private var family: String?
    @State private var search = ""
    @State private var path: [String] = []
    @State private var detail: MolibooRegistryCharacter?
    @State private var toast: String?
    /// Round 45: marketplace sort, remembered.
    @AppStorage("moliboo.marketplace.sort") private var sortRaw = MolibooMarketSort.number.rawValue
    private let registry = MolibooRegistryStore.bundled
    @State private var manager = MolibooPackageManager.shared

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if let registry {
                    loaded(registry)
                } else {
                    ContentUnavailableView("Catalogue unavailable", systemImage: "questionmark.circle", description: Text("The Moliboo registry is not in this build."))
                }
            }
            .navigationTitle("Moliboos")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: String.self) { id in
                if let registry, let fam = registry.family(id: id) {
                    MolibooFamilyCollection(family: fam, characters: registry.characters(in: fam.id)) { detail = $0 }
                } else {
                    ContentUnavailableView("Family unavailable", systemImage: "questionmark.circle")
                }
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .sheet(item: $detail) { character in
                Group {
                    // Shared-sheet step 5.
                    ModulaSheet(sizing: .full) {
                        NavigationStack {
                            MolibooMarketplaceDetail(character: character, family: registry?.family(id: character.familyId))
                                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { detail = nil } } }
                        }
                    }
                }
                .modulaSheetStyle()
            }
        }
        .overlay(alignment: .bottom) {
            if let toast {
                ModulaInlineToast(text: toast, font: .subheadline.weight(.semibold))
                    .padding(.bottom, ModulaSpacing.lg)
                    .transition(.opacity)
            }
        }
        .accessibilityIdentifier("moliboo.marketplace")
        .task {
            // Speed audit #12: refreshCatalog() now no-ops once loaded and
            // refreshIfNeeded() once ownership was confirmed online, so
            // re-opening the Marketplace no longer re-fetches both.
            await MolibooPackageManager.shared.refreshCatalog()
            if app.auth.isSignedIn { await app.molibooOwnership.refreshIfNeeded() }
        }
    }

    private func flash(_ text: String) {
        toast = text
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.6))
            if toast == text { toast = nil }
        }
    }

    private func loaded(_ registry: MolibooCharacterRegistry) -> some View {
        let drafts = MolibooMarketplaceFacts.drafts(in: registry)
        let families = MolibooMarketplaceFacts.families(in: registry)
        let filtered = MolibooMarketplaceFacts.showing(drafts, family: family, search: search, families: families)
        let shown = (MolibooMarketSort(rawValue: sortRaw) ?? .number).apply(filtered)
        return VStack(spacing: 0) {
            tabBar
            catalogueTruth
                .padding(.horizontal, ModulaSpacing.md)
                .padding(.bottom, ModulaSpacing.xs)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    switch tab {
                    case .discover:
                        discover(drafts, families: families)
                    case .families:
                        familyBanners(families, registry: registry)
                    case .stickers:
                        MolibooStickerBrowser(notify: flash)
                    case .marketplace:
                        marketplace(shown, families: families)
                    }
                }
                .padding(.vertical, ModulaSpacing.sm)
                .id(tab)
                .transition(.opacity.combined(with: .offset(y: 8)))
            }
            .scrollDismissesKeyboard(.immediately)
            .animation(.smooth(duration: 0.25), value: tab)
        }
        .transaction { if reduceMotion { $0.disablesAnimations = true } }
    }

    /// What is actually published, from the live package catalogue —
    /// never from the bundled draft registry. An empty catalogue says
    /// so plainly instead of dressing a preview as a shop, and a failed
    /// check is a failed check, not an empty shelf.
    private var catalogueTruth: some View {
        let symbol: String
        let title: String
        let detail: String
        if manager.catalogLoaded, manager.catalog.isEmpty {
            symbol = "storefront"
            title = "No packs published yet"
            detail = "Series 2 is a preview today: meet the characters, with nothing on sale and no prices. Your bonded Moliboo is never part of any catalogue."
        } else if manager.catalogLoaded {
            symbol = "checkmark.shield"
            title = "\(manager.catalog.count) published pack\(manager.catalog.count == 1 ? "" : "s")"
            detail = "Ownership is confirmed by GreenField before anything installs. Your bonded Moliboo is never part of any catalogue."
        } else if let error = manager.lastError {
            symbol = "exclamationmark.triangle"
            title = "Could not check what is published"
            detail = error
        } else {
            symbol = "arrow.clockwise"
            title = "Checking what is published…"
            detail = "The characters below are the Series 2 preview either way."
        }
        return HStack(alignment: .top, spacing: ModulaSpacing.sm) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Text(detail).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if !manager.catalogLoaded, manager.lastError != nil {
                Button("Try again") { Task { await manager.refreshCatalog(force: true) } }
                    .font(.footnote.weight(.semibold))
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("moliboo.marketplace.retry")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(ModulaSpacing.sm)
        .background(Color.primary.opacity(0.045),
                    in: RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("moliboo.marketplace.truth")
    }

    private var tabBar: some View {
        ModulaSegmentedControl("Marketplace", selection: $tab, options: MolibooMarketplaceTab.allCases, symbol: { $0.symbol },
                               identifier: { "moliboo.marketplace.tab.\($0.rawValue)" }) { $0.title }
            .padding(.horizontal, ModulaSpacing.md)
        .padding(.vertical, ModulaSpacing.xs)
    }

    // MARK: Discover

    private func discover(_ drafts: [MolibooRegistryCharacter], families: [MolibooRegistryFamily]) -> some View {
        let hero = drafts.first
        return VStack(alignment: .leading, spacing: 18) {
            MolibooHeroBanner(eyebrow: "SERIES 2 · \(drafts.count) NEW MOLIBOOS", title: "Discover\nMoliboos",
                              subtitle: "Ten new families, drawn live with the same rig as the originals.",
                              colors: [Color(red: 0.42, green: 0.72, blue: 0.98), Color(red: 0.78, green: 0.66, blue: 0.98)],
                              kind: hero?.kind, action: ("Explore", { HapticEngine.shared.play(.selection); tab = .marketplace }))
                .padding(.horizontal, ModulaSpacing.md)
            familyChips(families, onPick: { tab = .marketplace })
            sectionHeader("Meet the families", trailing: "\(families.count) families")
            // Round 45 speed: members grouped once per pass (was one filter over every draft per family tile).
            let membersByFamily = Dictionary(grouping: drafts, by: \.familyId)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: ModulaSpacing.sm) {
                    ForEach(families) { fam in
                        Button { path.append(fam.id) } label: { familyTile(fam, members: membersByFamily[fam.id] ?? []) }
                            .buttonStyle(MolibooSpringPressStyle())
                            .accessibilityIdentifier("moliboo.marketplace.family.\(fam.id)")
                    }
                }
                .padding(.horizontal, ModulaSpacing.md)
            }
            .modulaHorizontalRail()
            sectionHeader("Series 2 preview", trailing: "Preview only")
            grid(Array(drafts.prefix(8)), families: families)
        }
    }

    private func familyTile(_ fam: MolibooRegistryFamily, members: [MolibooRegistryCharacter]) -> some View {
        let c = MolibooFamilyStyle.color(fam)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: -18) {
                ForEach(Array(members.prefix(3).enumerated()), id: \.offset) { _, m in
                    if let k = m.kind { ModulaMascotFigure(kind: k, pose: .still(), size: 34).frame(width: 68, height: 64) }
                }
            }
            .frame(height: 64)
            Text(fam.name).font(.headline).foregroundStyle(.primary)
            Text(rangeLabel(fam)).font(.caption.monospaced()).foregroundStyle(.secondary)
        }
        .padding(ModulaSpacing.sm)
        .frame(width: 176, alignment: .leading)
        .background(LinearGradient(colors: [c.opacity(0.32), c.opacity(0.12)], startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: ModulaRadius.panel, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: ModulaRadius.panel, style: .continuous).stroke(c.opacity(0.35), lineWidth: 1))
    }

    // MARK: Families

    private func familyBanners(_ families: [MolibooRegistryFamily], registry: MolibooCharacterRegistry) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(families) { fam in
                let members = registry.characters(in: fam.id)
                Button { path.append(fam.id) } label: {
                    MolibooHeroBanner(eyebrow: "\(fam.label.uppercased()) · \(rangeLabel(fam))", title: fam.name,
                                      subtitle: fam.artDirection ?? (members.count == 1 ? "1 character" : "\(members.count) characters"),
                                      colors: MolibooFamilyStyle.gradient(fam), kind: members.first?.kind, action: nil, compact: true)
                }
                .buttonStyle(MolibooSpringPressStyle())
                .accessibilityIdentifier("moliboo.marketplace.familybanner.\(fam.id)")
            }
        }
        .padding(.horizontal, ModulaSpacing.md)
    }

    // MARK: Marketplace

    private func marketplace(_ shown: [MolibooRegistryCharacter], families: [MolibooRegistryFamily]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search Moliboos…", text: $search)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .accessibilityIdentifier("moliboo.marketplace.search")
                ModulaClearFieldButton(isVisible: !search.isEmpty) { search = "" }
            }
            .padding(.horizontal, 14).padding(.vertical, 11)
            .modulaGlass(in: Capsule(), interactive: false)
            .padding(.horizontal, ModulaSpacing.md)
            familyChips(families, onPick: nil)
            HStack(spacing: ModulaSpacing.xs) {
                Text("\(shown.count) \(shown.count == 1 ? "Moliboo" : "Moliboos")").font(.subheadline.weight(.semibold))
                    .contentTransition(.numericText())
                    .animation(.snappy, value: shown.count)
                Spacer(minLength: 4)
                sortMenu
                if !shown.isEmpty {
                    // Round 45: open a random Moliboo from what's shown.
                    Button {
                        HapticEngine.shared.play(.selection)
                        detail = shown.randomElement()
                    } label: {
                        Image(systemName: "dice")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 36, height: 36)
                    }
                    .modulaGlass(in: Circle(), interactive: true)
                    .accessibilityLabel("Surprise me")
                    .accessibilityHint("Opens a random Moliboo")
                    .accessibilityIdentifier("moliboo.marketplace.surprise")
                }
            }
            .padding(.horizontal, ModulaSpacing.md)
            if shown.isEmpty {
                ContentUnavailableView {
                    Label(search.isEmpty ? "No Moliboos here yet" : "No matches for “\(search)”", systemImage: "magnifyingglass")
                } description: {
                    Text("Try another name or family.")
                } actions: {
                    Button("Show all Moliboos") { search = ""; family = nil }
                        .buttonStyle(.modulaSecondary)
                }
            } else {
                grid(shown, families: families)
            }
            Text(MolibooMarketplaceFacts.extrasReason)
                .font(.caption).foregroundStyle(.secondary).padding(.horizontal, ModulaSpacing.md)
        }
    }

    private func grid(_ characters: [MolibooRegistryCharacter], families: [MolibooRegistryFamily]) -> some View {
        // Round 45 speed: one id → family table instead of a linear `first` per card.
        let familyByID = Dictionary(families.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return LazyVGrid(columns: ModulaGrid.columns(2, spacing: ModulaSpacing.gutter), spacing: ModulaSpacing.gutter) {
            ForEach(characters) { character in
                Button { HapticEngine.shared.play(.selection); detail = character } label: {
                    MolibooMarketCard(character: character, family: familyByID[character.familyId])
                }
                .buttonStyle(MolibooSpringPressStyle())
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(character.name), number \(character.number), Series 2 preview")
                .accessibilityIdentifier("moliboo.marketplace.\(character.key)")
            }
        }
        .padding(.horizontal, ModulaSpacing.md)
    }

    private func familyChips(_ families: [MolibooRegistryFamily], onPick: (() -> Void)?) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: ModulaSpacing.xs) {
                chip("All", color: .primary, selected: family == nil) { family = nil; onPick?() }
                ForEach(families) { item in
                    chip(item.label, color: MolibooFamilyStyle.color(item), selected: family == item.id) { family = item.id; onPick?() }
                }
            }
            .padding(.horizontal, ModulaSpacing.md)
        }
        .modulaHorizontalRail()
    }

    /// Round 45: the shared ModulaChip (family colour dot; black/white when selected) replaces the
    /// hand-built capsule that duplicated it.
    private func chip(_ title: String, color: Color, selected: Bool, action: @escaping () -> Void) -> some View {
        ModulaChip(title: title, selected: selected, dot: color, action: action)
    }

    private var sortMenu: some View {
        Menu {
            Picker("Sort", selection: $sortRaw) {
                ForEach(MolibooMarketSort.allCases) { sort in
                    Label(sort.title, systemImage: sort.symbol).tag(sort.rawValue)
                }
            }
        } label: {
            Label(MolibooMarketSort(rawValue: sortRaw)?.title ?? "Sort", systemImage: "arrow.up.arrow.down")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.primary)
                .padding(.horizontal, 12)
                .frame(minHeight: 44)
        }
        .modulaGlass(in: Capsule(), interactive: true)
        .accessibilityLabel("Sort Moliboos")
        .accessibilityIdentifier("moliboo.marketplace.sort")
    }

    private func sectionHeader(_ title: String, trailing: String) -> some View {
        ModulaSectionHeader(title: title, trailing: trailing)
            .padding(.horizontal, ModulaSpacing.md)
    }

    private func rangeLabel(_ family: MolibooRegistryFamily) -> String {
        guard family.range.count == 2 else { return family.label }
        return "#\(family.range[0])–\(family.range[1])"
    }
}

// MARK: - Shared pieces

enum MolibooFamilyStyle {
    static func color(_ family: MolibooRegistryFamily?) -> Color {
        family?.accentHex.flatMap { Color(molibooHex: $0) } ?? Color(red: 0.21, green: 0.61, blue: 0.67)
    }
    static func gradient(_ family: MolibooRegistryFamily?) -> [Color] {
        let c = color(family)
        return [c.opacity(0.95), c.opacity(0.45)]
    }
}

extension MolibooMarketplaceTab {
    var symbol: String {
        switch self {
        case .discover: "sparkles"
        case .families: "square.grid.2x2"
        case .stickers: "face.smiling"
        case .marketplace: "storefront"
        }
    }
}

/// Banner with a big live figure (mockup 01 / 03).
struct MolibooHeroBanner: View {
    let eyebrow: String
    let title: String
    let subtitle: String
    let colors: [Color]
    let kind: ModulaMascotKind?
    let action: (String, () -> Void)?
    var compact = false

    var body: some View {
        HStack(alignment: .center, spacing: 0) {
            VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                Text(eyebrow).font(.caption.weight(.bold)).foregroundStyle(.white.opacity(0.85))
                Text(title).font(compact ? .title2.weight(.bold) : .largeTitle.weight(.bold)).foregroundStyle(.white)
                    .fixedSize(horizontal: false, vertical: true)
                    .shadow(color: .black.opacity(0.22), radius: 6, y: 2)
                Text(subtitle).font(.subheadline).foregroundStyle(.white.opacity(0.9)).lineLimit(3)
                if let action {
                    Button(action: action.1) {
                        Label(action.0, systemImage: "arrow.right").font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14).padding(.vertical, ModulaSpacing.xs)
                            .background(.white, in: Capsule()).foregroundStyle(.black)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, ModulaSpacing.xxs)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let kind {
                ModulaMascotFigure(kind: kind, pose: MascotPose(t: 0.4, mood: .wave, amp: 1), size: compact ? 52 : 70)
                    .frame(width: compact ? 104 : 140, height: compact ? 99 : 133)
                    .accessibilityHidden(true)
            }
        }
        .padding(compact ? 16 : 20)
        .frame(minHeight: compact ? 130 : 190)
        .background {
            // Light family gradients + white text: a soft bottom-leading scrim keeps it readable.
            ZStack {
                LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
                LinearGradient(colors: [.black.opacity(0.22), .clear], startPoint: .bottomLeading, endPoint: .center)
            }
            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        }
        .overlay(alignment: .topTrailing) {
            ZStack {
                Circle().fill(.white.opacity(0.18)).frame(width: 14).offset(x: -40, y: 24)
                Circle().fill(.white.opacity(0.14)).frame(width: 9).offset(x: -96, y: 40)
                Circle().fill(.white.opacity(0.2)).frame(width: 6).offset(x: -24, y: 60)
            }
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }
}

/// Rich card (mockup 01): tinted stage with the live figure, badge, number · family, name, title, state.
struct MolibooMarketCard: View {
    let character: MolibooRegistryCharacter
    let family: MolibooRegistryFamily?
    @Environment(AppEnvironment.self) private var app
    @State private var manager = MolibooPackageManager.shared

    var body: some View {
        let c = MolibooFamilyStyle.color(family)
        let state = resolvedState
        return VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
            ZStack(alignment: .topLeading) {
                RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous)
                    .fill(LinearGradient(colors: [c.opacity(0.28), c.opacity(0.1)], startPoint: .top, endPoint: .bottom))
                MolibooMarketplaceArtwork(character: character, tint: c)
                    .padding(6)
                Text("✦ Series 2").font(.caption2.weight(.bold))
                    .padding(.horizontal, ModulaSpacing.xs).padding(.vertical, ModulaSpacing.xxs)
                    .background(.white.opacity(0.9), in: Capsule()).foregroundStyle(c)
                    .padding(ModulaSpacing.xs)
            }
            .frame(height: 140)
            Text("#\(character.catalogueNumber) · \((family?.label ?? character.familyId).uppercased())")
                .font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, ModulaSpacing.xxs)
            // Round 39: wrap, never truncate.
            Text(character.name).font(.headline).fixedSize(horizontal: false, vertical: true)
            Text(character.title).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            MolibooMarketStateChip(state: state, tint: c)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: ModulaRadius.panel, style: .continuous))
        // No per-card shadow: a lazy grid of blurred shadows is the
        // classic scroll cost, and the stroke already separates cards.
        .overlay(RoundedRectangle(cornerRadius: ModulaRadius.panel, style: .continuous).stroke(Color.primary.opacity(0.08), lineWidth: 1))
    }

    /// Round 39 speed: one read of the computed `updates` / `installedVersions` per render.
    private var resolvedState: MolibooMarketCardState {
        let update = manager.updates.first(where: { $0.packageId == character.packageId })
        let installed = update == nil && manager.installedVersions[character.packageId] != nil
        return .resolve(
            updateVersion: update?.version,
            installed: installed,
            owned: app.molibooOwnership.owns(characterID: character.id)
        )
    }
}

/// Family collection (mockup 03): banner + "Meet <family>" two-column rows.
struct MolibooFamilyCollection: View {
    let family: MolibooRegistryFamily
    let characters: [MolibooRegistryCharacter]
    let open: (MolibooRegistryCharacter) -> Void

    var body: some View {
        let c = MolibooFamilyStyle.color(family)
        ScrollView {
            VStack(alignment: .leading, spacing: ModulaSpacing.md) {
                MolibooHeroBanner(eyebrow: "\(family.label.uppercased()) · #\(family.range.first ?? 0)–\(family.range.last ?? 0)",
                                  title: family.name, subtitle: family.artDirection ?? family.palette ?? "",
                                  colors: MolibooFamilyStyle.gradient(family), kind: characters.first?.kind, action: nil)
                HStack {
                    Text("Meet \(family.name)").font(.title3.weight(.bold))
                    Spacer()
                    Text("\(characters.count) \(characters.count == 1 ? "character" : "characters")").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
                LazyVGrid(columns: ModulaGrid.columns(2, spacing: ModulaSpacing.gutter), spacing: ModulaSpacing.gutter) {
                    ForEach(characters) { m in
                        Button { open(m) } label: {
                            HStack(spacing: ModulaSpacing.xs) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: ModulaRadius.tile, style: .continuous).fill(c.opacity(0.18))
                                    MolibooMarketplaceArtwork(character: m, tint: c).padding(ModulaSpacing.hairline)
                                }
                                .frame(width: 70, height: 70)
                                VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                                    Text("#\(m.catalogueNumber)").font(.caption2).foregroundStyle(.secondary)
                                    Text(m.name).font(.subheadline.weight(.bold)).lineLimit(1)
                                    Label("View", systemImage: "arrow.up.right").font(.caption2.weight(.semibold)).foregroundStyle(.primary)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(ModulaSpacing.xs)
                            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous).stroke(Color.primary.opacity(0.08), lineWidth: 1))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("moliboo.marketplace.collection.\(m.key)")
                    }
                }
            }
            .padding(ModulaSpacing.md)
        }
        .navigationTitle(family.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct MolibooMarketplaceDetail: View {
    let character: MolibooRegistryCharacter
    let family: MolibooRegistryFamily?
    @Environment(AppEnvironment.self) private var app
    @State private var mood: MolibooStickerExpression = MolibooStickerExpression.all[0]
    @State private var copied: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var manager = MolibooPackageManager.shared
    @State private var operationInFlight = false
    @State private var operationMessage: String?
    /// Speed: the detail mascot used to animate at 30 fps indefinitely while the
    /// page was just being read. It now settles to a still pose 8 s after it
    /// appears (or after a tap cycles the expression), and wakes again on tap.
    @State private var mascotLive = true
    @State private var mascotSettleTask: Task<Void, Never>?
    private var installedVersion: String? {
        MolibooPackageManager.shared.runtime.store.index(character.packageId).active
    }

    private func armMascotSettle() {
        mascotSettleTask?.cancel()
        mascotLive = true
        mascotSettleTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled else { return }
            mascotLive = false
        }
    }

    var body: some View {
        let c = MolibooFamilyStyle.color(family)
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ZStack(alignment: .topLeading) {
                    RoundedRectangle(cornerRadius: 28, style: .continuous)
                        .fill(LinearGradient(colors: [c.opacity(0.35), c.opacity(0.1)], startPoint: .top, endPoint: .bottom))
                    if let kind = character.kind {
                        // Paused under Reduce Motion / in the background (saves battery); tap to cycle expressions.
                        // Settles to a still pose after 8 s of reading, so the page doesn't
                        // cost 30 fps of figure redraws indefinitely.
                        TimelineView(.animation(minimumInterval: 1 / 30, paused: !mascotLive || reduceMotion || scenePhase != .active)) { ctx in
                            ModulaMascotFigure(kind: kind, pose: MascotPose(t: ctx.date.timeIntervalSinceReferenceDate, mood: mood.mood, amp: reduceMotion ? 0 : 1), size: 120)
                        }
                        .frame(maxWidth: .infinity).frame(height: 240)
                        .contentShape(Rectangle())
                        .onTapGesture {
                            armMascotSettle()
                            let all = MolibooStickerExpression.all
                            if let i = all.firstIndex(of: mood) { mood = all[(i + 1) % all.count] }
                            HapticEngine.shared.play(.lightImpact)
                        }
                        .accessibilityLabel("\(character.name), \(mood.label)")
                        .accessibilityHint("Tap for the next expression")
                        .accessibilityAddTraits(.isButton)
                        .onAppear { armMascotSettle() }
                        .onDisappear { mascotSettleTask?.cancel() }
                    } else {
                        MolibooMarketplaceArtwork(character: character, tint: c).frame(height: 240).padding(ModulaSpacing.sm)
                    }
                    Text(installedVersion == nil ? "✦ Series 2 · Preview" : "✦ Series 2 · Pack installed").font(.caption.weight(.bold))
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(.white.opacity(0.9), in: Capsule()).foregroundStyle(c)
                        .padding(ModulaSpacing.sm)
                }
                .frame(height: 260)
                VStack(spacing: ModulaSpacing.xxs) {
                    Text("#\(character.catalogueNumber) · \((family?.name ?? character.familyId).uppercased())")
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Text(character.name).font(.system(.largeTitle, design: .rounded).weight(.bold))
                    Text(character.title).font(.title3).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    if !character.traits.isEmpty {
                        HStack(spacing: ModulaSpacing.xs) {
                            ForEach(Array(character.traits.prefix(4).enumerated()), id: \.offset) { _, trait in
                                Text(trait).font(.caption.weight(.semibold))
                                    .padding(.horizontal, ModulaSpacing.sm).padding(.vertical, 6)
                                    .modulaGlass(in: Capsule(), interactive: false)
                            }
                        }
                        .padding(.top, 6)
                    }
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Meet \(character.name)").font(.title3.weight(.bold))
                    Text(character.personality.description).font(.body)
                    Text(character.personality.disclaimer).font(.caption).foregroundStyle(.secondary)
                }
                if let kind = character.kind {
                    VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                        HStack {
                            Text("Expressions").font(.title3.weight(.bold))
                            Spacer()
                            Text("Tap to preview").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        }
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: ModulaSpacing.xs) {
                                ForEach(MolibooStickerExpression.all) { e in
                                    Button { mood = e; HapticEngine.shared.play(.selection) } label: {
                                        VStack(spacing: ModulaSpacing.hairline) {
                                            ModulaMascotFigure(kind: kind, pose: e.pose, size: 26).frame(width: 56, height: 50)
                                            Text(e.label).font(.caption2)
                                        }
                                        .padding(6)
                                        .background((mood == e ? c.opacity(0.25) : Color.primary.opacity(0.05)), in: RoundedRectangle(cornerRadius: ModulaRadius.tile, style: .continuous))
                                        .overlay(RoundedRectangle(cornerRadius: ModulaRadius.tile, style: .continuous).stroke(Color.primary.opacity(mood == e ? 0.5 : 0), lineWidth: 1.5))
                                    }
                                    .buttonStyle(MolibooSpringPressStyle())
                                    .accessibilityAddTraits(mood == e ? .isSelected : [])
                                }
                            }
                        }
                        .modulaHorizontalRail()
                    }
                    VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                        Text("Stickers").font(.title3.weight(.bold))
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(MolibooStickerExpression.all.prefix(6)) { e in
                                    Button {
                                        let ok = MolibooStickerExpression.copy(kind: kind, e)
                                        HapticEngine.shared.play(ok ? .success : .failure)
                                        let text = ok ? "\(e.label) sticker copied" : "Couldn't make that sticker"
                                        withAnimation(.snappy) { copied = text }
                                        Task { @MainActor in
                                            try? await Task.sleep(for: .seconds(2))
                                            if copied == text { withAnimation(.snappy) { copied = nil } }
                                        }
                                    } label: { MolibooStickerArt(kind: kind, expression: e, size: 84) }
                                    .buttonStyle(MolibooSpringPressStyle())
                                    .accessibilityLabel("\(character.name) \(e.label) sticker")
                                }
                            }
                        }
                        .modulaHorizontalRail()
                        if let copied {
                            Label(copied, systemImage: "checkmark.circle.fill").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                .transition(.opacity.combined(with: .offset(y: 4)))
                        }
                    }
                }
                if let family {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Family").font(.title3.weight(.bold))
                        Text(family.name).font(.body.weight(.semibold))
                        if let direction = family.artDirection { Text(direction).font(.body) }
                        if let palette = family.palette { Text(palette).font(.caption).foregroundStyle(.secondary) }
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Artwork").font(.title3.weight(.bold))
                    if character.kind != nil {
                        Text("Drawn live by the Moliboo rig, like #001–115: wardrobe, expressions and motion work the same.")
                    } else if let installedVersion {
                        Text("Installed pack \(installedVersion). The portrait is the full image from that pack.")
                    } else {
                        Text("Not installed. The figure above is a placeholder until the on-demand pack is installed.")
                    }
                    Text(character.wearable ? "Wardrobe items fit through the shared rig anchors. Equipped state follows your Modula account." : "This character does not support wardrobe items.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Button {
                    Task { await installOrEquip() }
                } label: {
                    HStack(spacing: ModulaSpacing.xs) {
                        if operationInFlight { ProgressView().controlSize(.small) }
                        Text(actionTitle).font(.headline)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, ModulaSpacing.sm)
                }
                .buttonStyle(.plain)
                .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous), interactive: app.auth.isSignedIn)
                .disabled(operationInFlight || !app.auth.isSignedIn || isEquipped)
                .accessibilityIdentifier("moliboo.marketplace.purchase")
                .accessibilityHint(actionHint)
                Text(operationMessage ?? app.molibooOwnership.error ?? actionHint)
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(ModulaSpacing.md)
        }
        .navigationTitle(character.name)
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("moliboo.marketplace.detail.\(character.key)")
        .task {
            await manager.refreshCatalog()
            if app.auth.isSignedIn { await app.molibooOwnership.refreshIfNeeded() }
        }
    }

    private var isOwned: Bool { app.molibooOwnership.owns(characterID: character.id) }
    private var isEquipped: Bool {
        app.molibooOwnership.outfit.items.contains { $0.slot == "character" && $0.character?.characterId == character.id && !$0.revoked }
    }
    private var latest: MolibooPackageDescriptor? { manager.latestByPackage[character.packageId] }

    private var actionTitle: String {
        if !app.auth.isSignedIn { return "Sign in to install" }
        if isEquipped { return "Equipped" }
        if !isOwned { return "Check ownership" }
        if let latest, installedVersion.map({ MolibooPackageValidator.compareSemVer(latest.version, $0) > 0 }) == true {
            return "Update signed pack"
        }
        if installedVersion == nil { return MolibooMarketplaceFacts.purchaseTitle }
        return "Equip \(character.name)"
    }

    private var actionHint: String {
        if !app.auth.isSignedIn { return "Sign in with the account that owns this Moliboo." }
        if !isOwned { return "This preview sells nothing. Installation needs ownership confirmed by GreenField, and a published pack." }
        return MolibooMarketplaceFacts.purchaseReason
    }

    private func installOrEquip() async {
        guard app.auth.isSignedIn, !operationInFlight else { return }
        operationInFlight = true
        defer { operationInFlight = false }
        await app.molibooOwnership.refresh()
        guard app.molibooOwnership.canActivate(characterID: character.id) else {
            operationMessage = app.molibooOwnership.error ?? "This account does not own \(character.name)."
            return
        }
        if latest == nil { await manager.refreshCatalog(force: true) }
        guard let descriptor = manager.latestByPackage[character.packageId] else {
            operationMessage = manager.lastError ?? "No approved signed pack is available."
            return
        }
        if installedVersion.map({ MolibooPackageValidator.compareSemVer(descriptor.version, $0) > 0 }) ?? true {
            guard await manager.install(descriptor) else {
                operationMessage = manager.lastError ?? "The signed pack could not be installed."
                return
            }
        }
        if await app.molibooOwnership.equip(character: character) {
            operationMessage = "\(character.name) is installed and equipped on your account."
        } else {
            operationMessage = app.molibooOwnership.error
        }
    }
}

struct MolibooMarketplaceArtwork: View {
    let character: MolibooRegistryCharacter
    var tint: Color?
    private var store: MolibooPackageStore { MolibooPackageManager.shared.runtime.store }

    var body: some View {
        // Native first: Series 2 is drawn by the same rig as #001–115. The package portrait is only a fallback.
        if let kind = character.kind {
            GeometryReader { geo in
                let s = max(1, min(geo.size.width / 2.0, geo.size.height / 1.9))
                ModulaMascotFigure(kind: kind, pose: .still(), size: s)
                    .frame(width: geo.size.width, height: geo.size.height)
            }
            .accessibilityLabel("\(character.name)")
        // Fit the whole portrait. A fill would crop it, and a cropped Moliboo is not shipped.
        } else if let data = store.activeMedia(packageId: character.packageId, path: "portrait.png"),
           let image = UIImage(data: data), image.size.width > 0, image.size.height > 0 {
            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .accessibilityLabel("\(character.name) portrait")
        } else {
            MolibooDraftSilhouette(tint: tint ?? Color(red: 0.21, green: 0.61, blue: 0.67))
                .accessibilityLabel("\(character.name) placeholder")
        }
    }
}

/// A drawn stand-in. It is not a cropped image.
struct MolibooDraftSilhouette: View {
    var tint: Color

    var body: some View {
        ZStack {
            Circle().fill(tint.opacity(0.85))
            Circle().stroke(Color.primary.opacity(0.2), lineWidth: 1.5)
            HStack(spacing: 10) {
                Circle().frame(width: 10, height: 10)
                Circle().frame(width: 10, height: 10)
            }
            .offset(y: -6)
            Capsule().frame(width: 18, height: 5).offset(y: 12)
        }
        .foregroundStyle(Color.primary.opacity(0.55))
        .padding(ModulaSpacing.xs)
    }
}
