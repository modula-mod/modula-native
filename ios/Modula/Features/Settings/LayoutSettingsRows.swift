import SwiftUI

// MARK: - Round 7: Layout preferences (Settings › Appearance › Layout)

/// "Media Grid": tile size for edge-to-edge photo/video grids (profile media, saved). The same
/// value the profile's Grid-size menu writes, so both stay in sync.
struct MediaGridSizeSettingsRow: View {
    @AppStorage(ModulaGridSize.storageKey) private var raw = ModulaGridSize.standard.rawValue

    @Environment(AppEnvironment.self) private var app
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
        HStack(spacing: ModulaLayout.iconRowSpacing) {
            SettingsIconTile(symbol: "square.grid.3x3")
            Text("Media Grid")
            Spacer(minLength: 8)
            Picker("Media Grid", selection: $raw) {
                ForEach(ModulaGridSize.allCases) { size in
                    Text(size.title).tag(size.rawValue)
                }
            }
            .pickerStyle(.menu)
            .labelsHidden()
        }
        .frame(minHeight: ModulaLayout.iconRowHeight)
        preview
        }
        .onChange(of: raw) { _, _ in HapticEngine.shared.play(.selection) }
        .accessibilityIdentifier("appearance.media-grid")
    }
    /// The real column count `ModulaGrid` derives for this width, size
    /// and Dynamic Type — abstract tiles, because inventing photos here
    /// would be decoration pretending to be your media.
    private var preview: some View {
        GeometryReader { proxy in
            let size = ModulaGridSize(rawValue: raw) ?? .standard
            let columns = ModulaGrid.mediaColumns(width: proxy.size.width, size: size,
                                                  accessibilitySize: dynamicTypeSize.isAccessibilitySize)
            HStack(spacing: 4) {
                ForEach(0..<columns, id: \.self) { index in
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(app.appearance.liveAccent.opacity(index.isMultiple(of: 2) ? 0.34 : 0.16))
                        .overlay {
                            Image(systemName: index.isMultiple(of: 2) ? "photo" : "play.fill")
                                .font(.caption2)
                                .foregroundStyle(app.appearance.liveAccent)
                        }
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Media grid example, \(columns) columns at this width")
        }
        .frame(height: 54)
        .accessibilityIdentifier("appearance.media-grid.preview")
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
