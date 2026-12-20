import SwiftUI

// MARK: - Round 7: Layout preferences (Settings › Appearance › Layout)

/// "Media Grid": tile size for edge-to-edge photo/video grids (profile media, saved). The same
/// value the profile's Grid-size menu writes, so both stay in sync.
struct MediaGridSizeSettingsRow: View {
    @AppStorage(ModulaGridSize.storageKey) private var raw = ModulaGridSize.standard.rawValue

    @Environment(AppEnvironment.self) private var app
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var width: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
        HStack(spacing: ModulaLayout.iconRowSpacing) {
            SettingsIconTile(symbol: "square.grid.3x3")
            Text("Media Grid")
            Spacer(minLength: 8)
            // The plain list stays, at equal weight: the diagrams
            // below are another way to choose the same real value,
            // never the only way.
            Picker("Media Grid", selection: $raw) {
                ForEach(ModulaGridSize.allCases) { size in
                    Text(size.title).tag(size.rawValue)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
        }
        .frame(minHeight: ModulaLayout.iconRowHeight)
        diagrams
        }
        .modulaMeasureWidth($width)
        .onChange(of: raw) { _, _ in HapticEngine.shared.play(.selection) }
        .accessibilityIdentifier("appearance.media-grid")
    }

    /// X find 466: choose the count by tapping its diagram. Each
    /// diagram is drawn from `MediaGridDiagramOption`, the same
    /// `ModulaGrid` calculation the grid itself uses at this width
    /// and Dynamic Type size, with the number in text beside it.
    /// Abstract tiles, because inventing photos here would be
    /// decoration pretending to be your media. Nothing is drawn
    /// until a real width is measured, so no diagram ever shows a
    /// fallback count the grid would not produce.
    @ViewBuilder
    private var diagrams: some View {
        let options = MediaGridDiagramOption.options(
            width: width, accessibilitySize: dynamicTypeSize.isAccessibilitySize)
        if !options.isEmpty {
            Group {
                if dynamicTypeSize.isAccessibilitySize {
                    VStack(spacing: ModulaSpacing.sm) {
                        ForEach(options) { diagram($0) }
                    }
                } else {
                    HStack(alignment: .top, spacing: ModulaSpacing.sm) {
                        ForEach(options) { diagram($0) }
                    }
                }
            }
            .accessibilityIdentifier("appearance.media-grid.preview")
        }
    }

    private func diagram(_ option: MediaGridDiagramOption) -> some View {
        let selected = option.size.rawValue == raw
        return Button {
            raw = option.size.rawValue
        } label: {
            VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                // Two rows of the real column count, so the
                // arrangement reads as a grid, not a strip.
                VStack(spacing: 3) {
                    ForEach(0..<2, id: \.self) { row in
                        HStack(spacing: 3) {
                            ForEach(0..<option.columns, id: \.self) { index in
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(app.appearance.liveAccent.opacity(
                                        (row + index).isMultiple(of: 2) ? 0.34 : 0.16))
                                    .frame(maxWidth: .infinity)
                                    .frame(height: 16)
                            }
                        }
                    }
                }
                .accessibilityHidden(true)
                HStack(spacing: 4) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(option.size.title)
                            .font(.caption.weight(selected ? .semibold : .regular))
                            .foregroundStyle(.primary)
                        Text(option.countText)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    // Selection is a tick and a heavier border, never
                    // colour alone.
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                            .accessibilityHidden(true)
                    }
                }
            }
            .padding(ModulaSpacing.sm)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(minHeight: ModulaLayout.minimumTouch)
            .contentShape(Rectangle())
            .overlay {
                RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous)
                    .strokeBorder(selected ? Color.primary : Color.primary.opacity(0.18),
                                  lineWidth: selected ? 2 : 1)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(option.accessibilityLabel)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("appearance.media-grid.diagram.\(option.size.rawValue)")
    }
}

/// "Centre Wide Layouts": on iPad and in landscape, text-heavy screens (post threads, In-Mail)
/// keep a readable line length instead of stretching edge to edge. No effect on phones in portrait.
struct ReadableWidthSettingsRow: View {
    @AppStorage(ModulaReadableWidthPreference.storageKey) private var enabled = true

    var body: some View {
        Toggle(isOn: $enabled) {
            HStack(spacing: ModulaLayout.iconRowSpacing) {
                SettingsIconTile(symbol: "rectangle.center.inset.filled")
                VStack(alignment: .leading, spacing: 1) {
                    Text("Centre Wide Layouts")
                    Text("iPad and landscape keep text at a comfortable width.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .toggleStyle(SettingsHapticToggleStyle())
        .frame(minHeight: ModulaLayout.iconRowHeight)
        .accessibilityIdentifier("appearance.readable-width")
    }
}
