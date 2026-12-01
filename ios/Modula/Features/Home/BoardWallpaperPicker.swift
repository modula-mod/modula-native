import SwiftUI

// Round 32: Board wallpaper picker with a live preview. Board ▸ ••• ▸ Wallpaper ▸ Choose Wallpaper…
// The top preview renders the real wallpaper with mock glass widgets; the grid below uses static
// gradient swatches (one live animated wallpaper at a time, never a grid of them).

struct BoardWallpaperOption: Identifiable, Hashable, Sendable {
    let id: String
    let title: String

    /// Built once: Spectral, the mesh palettes, the nature scenes, then None.
    @MainActor static let all: [BoardWallpaperOption] = {
        var out = [BoardWallpaperOption(id: "spectral", title: "Spectral")]
        out += ModulaMeshPalette.allCases.map { BoardWallpaperOption(id: "mesh.\($0.rawValue)", title: $0.title) }
        out += NatureWallpaperView.Kind.allCases.map {
            BoardWallpaperOption(id: $0.rawValue, title: MessagesWallpaperTheme(rawValue: $0.rawValue)?.title ?? $0.rawValue.capitalized)
        }
        out.append(BoardWallpaperOption(id: "none", title: "None"))
        return out
    }()
}

enum BoardWallpaperSwatch {
    @MainActor static func colors(_ name: String) -> [Color] {
        if name == "none" { return [Color(uiColor: .systemBackground), Color(uiColor: .secondarySystemBackground)] }
        if name == "spectral" { return [Color(hex: "#1A1033"), Color(hex: "#5B2A86"), Color(hex: "#E0569B")] }
        if let palette = BoardWallpaper.meshPalette(name) { return Array(palette.colors(dark: true).prefix(4)) }
        if let kind = NatureWallpaperView.Kind(rawValue: name) { return NatureWallpaperView.base(kind, dark: true) }
        return [.black]
    }
}

struct BoardWallpaperPicker: View {
    let current: String
    var onApply: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pending: String?

    private var shown: String { pending ?? current }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    preview
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 12)], spacing: 14) {
                        ForEach(BoardWallpaperOption.all) { option in swatch(option) }
                    }
                }
                .padding(.horizontal, ModulaLayout.contentInset)
                .padding(.bottom, 24)
            }
            .safeAreaInset(edge: .bottom) {
                Button {
                    HapticEngine.shared.play(.success)
                    onApply(shown)
                    dismiss()
                } label: {
                    Text(shown == current ? "Keep Wallpaper" : "Set Wallpaper").frame(maxWidth: .infinity)
                }
                .buttonStyle(.modulaPrimary)
                .padding(.horizontal, ModulaLayout.contentInset)
                .padding(.bottom, 8)
                .accessibilityIdentifier("board.wallpaper.apply")
            }
            .navigationTitle("Wallpaper")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
        .presentationDetents([.large])
        .modulaSheetStyle()
    }

    /// The real wallpaper with four mock glass widgets, so you see how faces read on it.
    private var preview: some View {
        ZStack {
            BoardWallpaper(name: shown)
                .id(shown)
                .transition(.opacity)
            VStack(spacing: 12) {
                HStack(spacing: 12) {
                    mockWidget(symbol: "clock", wide: false)
                    mockWidget(symbol: "sun.max", wide: false)
                }
                mockWidget(symbol: "music.note", wide: true)
            }
            .padding(18)
            .environment(\.colorScheme, shown == "none" ? .light : .dark)
        }
        .frame(height: 250)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: shown)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Preview of \(BoardWallpaperOption.all.first { $0.id == shown }?.title ?? shown) wallpaper")
        .accessibilityIdentifier("board.wallpaper.preview")
    }

    private func mockWidget(symbol: String, wide: Bool) -> some View {
        Image(systemName: symbol)
            .font(.title2.weight(.semibold))
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity)
            .frame(height: wide ? 64 : 84)
            .modulaGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous), interactive: false)
    }

    private func swatch(_ option: BoardWallpaperOption) -> some View {
        let selected = option.id == shown
        return Button {
            HapticEngine.shared.play(.selection)
            pending = option.id
        } label: {
            VStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(LinearGradient(colors: BoardWallpaperSwatch.colors(option.id), startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(height: 96)
                    .overlay {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(selected ? Color.primary : Color.primary.opacity(0.1), lineWidth: selected ? 2.5 : 1)
                    }
                    .overlay(alignment: .topTrailing) {
                        if option.id == current {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.callout)
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(Color.modulaOnPrimary, Color.modulaPrimaryFill)
                                .padding(6)
                        }
                    }
                    .scaleEffect(selected && !reduceMotion ? 1.03 : 1)
                    .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: selected)
                Text(option.title)
                    .font(.caption.weight(selected ? .semibold : .regular))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .buttonStyle(ModulaPressStyle(scale: 0.95, haptic: nil))
        .accessibilityLabel(option.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("board.wallpaper.\(option.id)")
    }
}

/// Round 32: gallery helpers. Category counts are built once (they were refiltered for every chip on
/// every gallery render); "On Board" counts how many of a kind your Board already has.
enum BoardGalleryFacts {
    @MainActor static let categoryCounts: [BoardWidgetCategory: Int] = {
        var counts: [BoardWidgetCategory: Int] = [.all: BoardWidgetKind.allCases.count]
        for kind in BoardWidgetKind.allCases { counts[kind.category, default: 0] += 1 }
        return counts
    }()

    static func onBoardCount(_ kind: BoardWidgetKind, in layout: BoardLayout) -> Int {
        layout.pages.reduce(0) { total, page in total + page.widgets.filter { $0.kinds.contains(kind) }.count }
    }
}
