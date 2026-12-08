import SwiftUI

// MARK: - P9 Stage 1: the effect browser
//
// The sheet the camera opens: search, categories, and a grid of
// effects with live thumbnails. Tapping an effect applies it
// immediately (the sheet stays open so the next one can be tried);
// Done closes. Favourites and recents are local; Forge effects show
// their author. Until the server registry ships, the Forge section is
// honestly empty — the browser says so instead of pretending.

struct CameraEffectBrowser: View {
    @Bindable var store: CameraEffectStore
    var selectedID: String?
    @Binding var intensity: Double
    var onSelect: (CameraEffect) -> Void

    @Environment(\.dismiss) private var dismiss

    private let columns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
    ]

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                searchField
                categoryRow
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        loadBanner
                        if !store.favouriteEffects.isEmpty && store.searchText.isEmpty {
                            section(title: "Favourites", effects: store.favouriteEffects)
                        }
                        if !store.recentEffects.isEmpty && store.searchText.isEmpty {
                            section(title: "Recent", effects: store.recentEffects)
                        }
                        if !store.forgeEffects.isEmpty {
                            section(title: "From Forge", effects: store.forgeEffects)
                        }
                        section(
                            title: store.selectedCategory?.title ?? "All effects",
                            effects: store.visibleEffects,
                            emptyText: emptyText
                        )
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                }
                if let selected = selectedEffect, selected.kind == .filter, !selected.isOriginal {
                    intensityRow(for: selected)
                }
            }
            .navigationTitle("Effects")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("effects.done")
                }
            }
            .task {
                await store.loadIfNeeded()
                await store.loadThumbnailsIfNeeded()
            }
        }
        .accessibilityIdentifier("effects.browser")
    }

    private var selectedEffect: CameraEffect? {
        guard let selectedID else { return nil }
        return store.effects.first { $0.id == selectedID }
    }

    @ViewBuilder
    private var loadBanner: some View {
        if case .failed = store.state, let message = store.lastError {
            Label(message, systemImage: "exclamationmark.triangle")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else if !store.hasServerEffects {
            Label(store.registryAvailable
                ? "No Forge effects yet — effects published through Forge will appear here."
                : "Forge effects will appear here once the effect registry ships.", systemImage: "wand.and.stars")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var emptyText: String? {
        if !store.visibleEffects.isEmpty { return nil }
        if !store.searchText.isEmpty { return "No effects match that search." }
        return "No effects in this category yet."
    }

    // MARK: - Search and categories

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search effects", text: $store.searchText)
                .accessibilityIdentifier("effects.search")
            if !store.searchText.isEmpty {
                Button {
                    store.searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
        .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.top, 10)
    }

    private var categoryRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                categoryChip(title: "All", selected: store.selectedCategory == nil) {
                    store.selectedCategory = nil
                }
                ForEach(CameraEffectCategory.allCases, id: \.self) { category in
                    categoryChip(title: category.title, selected: store.selectedCategory == category) {
                        store.selectedCategory = category
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
    }

    private func categoryChip(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.subheadline.weight(selected ? .semibold : .regular))
                .foregroundStyle(selected ? Color.white : Color.primary)
                .padding(.horizontal, 14)
                .frame(height: 32)
                .background(selected ? Color.accentColor : Color.secondary.opacity(0.12), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: - Sections and tiles

    private func section(title: String, effects: [CameraEffect], emptyText: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.headline)
            if effects.isEmpty {
                if let emptyText {
                    Text(emptyText)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            } else {
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(effects) { effect in
                        tile(for: effect)
                    }
                }
            }
        }
    }

    private func tile(for effect: CameraEffect) -> some View {
        Button {
            onSelect(effect)
            store.recordUse(effect)
            HapticEngine.shared.play(.selection)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                ZStack(alignment: .topTrailing) {
                    tileArt(for: effect)
                    if store.isFavourite(effect) {
                        Image(systemName: "star.fill")
                            .font(.caption2)
                            .foregroundStyle(.yellow)
                            .padding(6)
                    }
                }
                Text(effect.title)
                    .font(.footnote.weight(.semibold))
                    .lineLimit(1)
                if let author = effect.author, effect.isForge {
                    Text(author)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                if !effect.requiredCapabilities.isEmpty {
                    HStack(spacing: 4) {
                        ForEach(effect.requiredCapabilities, id: \.self) { capability in
                            Text(capability.badgeTitle)
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.accentColor.opacity(0.85), in: Capsule())
                        }
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .overlay {
            if effect.id == selectedID {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.accentColor, lineWidth: 2.5)
            }
        }
        .contextMenu {
            Button(store.isFavourite(effect) ? "Remove from favourites" : "Add to favourites") {
                store.toggleFavourite(effect)
            }
        }
        .accessibilityLabel(effect.requiredCapabilities.isEmpty
            ? "\(effect.title) effect"
            : "\(effect.title) effect, needs \(effect.requiredCapabilities.map(\.title).joined(separator: ", "))")
        .accessibilityAddTraits(effect.id == selectedID ? .isSelected : [])
        .accessibilityIdentifier("effects.tile.\(effect.id)")
    }

    private func tileArt(for effect: CameraEffect) -> some View {
        ZStack {
            if let thumb = store.thumbnail(for: effect) {
                Image(uiImage: thumb)
                    .resizable()
                    .scaledToFill()
            } else {
                Color.secondary.opacity(0.12)
            }
            if effect.showsGlyphTile {
                if let glyph = effect.faceOverlayGlyph {
                    Text(glyph)
                        .font(.system(size: 34))
                } else {
                    Image(systemName: effect.systemImage)
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(.white)
                }
            }
            if let badge = badgeText(for: effect) {
                Text(badge)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.black.opacity(0.55), in: Capsule())
                    .padding(6)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            }
        }
        .frame(height: 104)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    /// Asset kinds (LUT / Overlay / Frame) and Forge effects get a badge;
    /// plain server filters and built-ins do not.
    private func badgeText(for effect: CameraEffect) -> String? {
        if let serverKind = effect.serverKind, serverKind != "filter" {
            switch serverKind {
            case "lut": return "LUT"
            case "overlay": return "Overlay"
            case "frame": return "Frame"
            default: return serverKind.capitalized
            }
        }
        if effect.isForge { return "Forge" }
        return nil
    }

    // MARK: - Intensity

    private func intensityRow(for effect: CameraEffect) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(effect.title).font(.subheadline.weight(.semibold))
                Spacer()
                Text("\(Int(intensity * 100))%")
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Slider(value: $intensity, in: 0...1, step: 0.05)
                .accessibilityLabel("Effect strength")
                .accessibilityIdentifier("effects.intensity")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color.secondary.opacity(0.08))
    }
}
