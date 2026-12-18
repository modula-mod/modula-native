import VisionKit
import SwiftUI

// MARK: - Shared Settings chrome

/// The intro at the top of a Settings leaf: the page's mark and what
/// the page is for, on the theme surface. It used to arrive invisible,
/// offset and bouncing, then animate itself in on appear — during the
/// push, so every page landed empty and then jumped, with a 30 fps
/// sparkle clock left running per page. It is now simply there, at
/// its final size, from the first frame of the transition. Pages
/// whose navigation title already names them pass `showsTitle: false`
/// so the name is said once, in the bar, and the intro carries only
/// what the bar cannot.
struct SettingsHeroBanner: View {
    var title: String
    var subtitle: String
    var symbol: String
    var showsTitle: Bool = true
    @Environment(AppEnvironment.self) private var app
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        // M07: an opaque, contrast-checked palette for whatever accent is live,
        // including any colour from the unrestricted custom wheel.
        let palette = SettingsHeroContrast.palette(
            for: app.appearance.liveAccent,
            increasedContrast: contrast == .increased || app.appearance.contrastTransparency == .higherContrast
        )
        HStack(alignment: .center, spacing: 14) {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(LinearGradient(
                    colors: [palette.top.color, palette.bottom.color],
                    startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 58, height: 58)
                .overlay {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(palette.glyph.color.opacity(0.16), lineWidth: 1)
                }
                .overlay {
                    Image(systemName: symbol)
                        .font(.system(size: 25, weight: .semibold))
                        .foregroundStyle(palette.glyph.color)
                }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                if showsTitle {
                    Text(title)
                        .font(.title3.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text(subtitle)
                    .font(showsTitle ? .subheadline : .body)
                    .foregroundStyle(showsTitle ? .secondary : .primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .settingsThemeSurface(radius: 26, tint: app.appearance.liveAccent)
        .accessibilityElement(children: .combine)
    }
}
/// Honest capability footnote shown under designed UI when Greenfield is unverified.
/// Honest capability footnote ("saved on this device", "not available
/// yet"). Copy must be plain language — no backend names or internal terms.
struct SettingsAPIFootnote: View {
    var text: String

    var body: some View {
        footnote
    }

    private var footnote: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "info.circle")
                .foregroundStyle(.secondary)
            Text(text)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .settingsThemeSurface(radius: ModulaRadius.medium)
        .accessibilityIdentifier("settings.api.footnote")
    }
}

struct SettingsFeatureTile: View {
    var title: String
    var detail: String
    var symbol: String
    var tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: symbol)
                .font(.title3.weight(.semibold))
                .foregroundStyle(tint)
                .frame(width: 36, height: 36)
                .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            Text(title)
                .font(.subheadline.weight(.semibold))
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 132, alignment: .topLeading)
        .settingsThemeSurface(radius: 18, tint: tint)
    }
}

struct SettingsPreviewRow: View {
    var title: String
    var subtitle: String
    var symbol: String
    var trailing: String? = nil
    var enabled: Bool = true

    var body: some View {
        HStack(spacing: 13) {
            Image(systemName: symbol)
                .frame(width: 28)
                .foregroundStyle(enabled ? AnyShapeStyle(TintShapeStyle()) : AnyShapeStyle(Color.secondary))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.body.weight(.medium))
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            if let trailing {
                Text(trailing)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 10)
        .opacity(enabled ? 1 : 0.55)
        .accessibilityElement(children: .combine)
    }
}

/// Designed leaf for capability-unavailable destinations — full UI, honest footnote.
struct SettingsDesignedUnavailableCanvas: View {
    var title: String
    var subtitle: String
    var symbol: String
    var tiles: [(title: String, detail: String, symbol: String)]
    var previewRows: [(title: String, subtitle: String, symbol: String)]
    var apiNote: String
    /// Real destinations that help today (shown instead of disabled preview rows).
    var alternatives: [(title: String, subtitle: String, symbol: String, route: SettingsRoute)] = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        SettingsScrollCanvas {
                SettingsHeroBanner(title: title, subtitle: subtitle, symbol: symbol, showsTitle: false)

                // Scope card: says plainly that nothing here is switchable in this version.
                // Planned capabilities are not rendered as disabled controls.
                ModulaCard {
                    HStack(alignment: .top, spacing: 14) {
                        // Reduced motion shows the same dashed circle, still
                        // (the CelebrationMoment symbol pattern).
                        if ModulaEffectGate.reduceMotion(reduceMotion) {
                            Image(systemName: "circle.dashed")
                                .font(.title2)
                                .foregroundStyle(.primary)
                        } else {
                            Image(systemName: "circle.dashed")
                                .font(.title2)
                                .foregroundStyle(.primary)
                                .symbolEffect(.rotate, options: .nonRepeating)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Not available in this version")
                                .font(.headline)
                            Text(apiNote)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .accessibilityElement(children: .combine)

                if !alternatives.isEmpty {
                    SettingsGroup(title: "What you can do now") {
                        VStack(spacing: 0) {
                            ForEach(Array(alternatives.enumerated()), id: \.offset) { index, row in
                                SettingsNavigationRow(title: row.title, subtitle: row.subtitle, symbol: row.symbol) {
                                    app.navigation.open(.settings(row.route))
                                }
                                if index < alternatives.count - 1 { SettingsDivider() }
                            }
                        }
                    }
                }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("settings.designed.unavailable")
    }
}

/// Every Settings page's scroll: one inset, one rhythm, one opaque
/// canvas. A plain `VStack`, not lazy — Settings pages are bounded,
/// and a lazy stack's estimated heights are exactly what made pages
/// jump and the scroll bar change size as groups realised. The
/// bottom padding is only the page's own air: the destination host
/// already reserves the floating chrome in the scroll margins, and
/// the old fixed 120 pt here stacked on top of it as a blank screenful.
struct SettingsScrollCanvas<Content: View>: View {
    /// Find 634, opt-in per page and per state: true only while the
    /// page is an empty or recovery state with nothing to read from
    /// the top. Rows, forms and skeletons keep the top.
    var centresShortContent = false
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                content
            }
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.top, 14)
            .padding(.bottom, 32)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .modulaCentresShortContent(centresShortContent)
        .settingsAnchorScrolling()
        .modulaSoftScrollEdge()
        .settingsFlowPage()
    }
}

// MARK: - Graphics

enum SettingsGraphicStyle: Hashable {
    case waves, rings, constellation, meter, filmstrip, orbit, grid, pulse, radar, stack, ribbon, badges
}

struct SettingsSceneGraphic: View {
    var style: SettingsGraphicStyle
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        Group {
            switch style {
            case .waves: SettingsWaveBarsGraphic()
            case .rings: SettingsRingsGraphic()
            case .constellation: SettingsConstellationGraphic()
            case .meter: SettingsMeterGraphic()
            case .filmstrip: SettingsFilmstripGraphic()
            case .orbit: SettingsOrbitGraphic()
            case .grid: SettingsTileGridGraphic()
            case .pulse: SettingsPulseGraphic()
            case .radar: SettingsRadarGraphic()
            case .stack: SettingsCardStackGraphic()
            case .ribbon: SettingsRibbonGraphic()
            case .badges: SettingsBadgesGraphic()
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 120)
        .background {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            app.appearance.liveAccent.opacity(0.14),
                            app.appearance.liveAccent.opacity(0.04)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        }
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(app.appearance.liveAccent.opacity(0.12), lineWidth: 1)
        }
        .accessibilityHidden(true)
    }
}

struct SettingsWaveBarsGraphic: View {
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        HStack(alignment: .center, spacing: 5) {
            ForEach(0..<22, id: \.self) { index in
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(app.appearance.liveAccent.opacity(0.3 + Double(index % 5) * 0.12))
                    .frame(width: 7, height: CGFloat(16 + (index * 7 % 11) * 6))
            }
        }
        .padding(.horizontal, 18)
    }
}

struct SettingsRingsGraphic: View {
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        ZStack {
            ForEach(0..<4, id: \.self) { ring in
                Circle()
                    .stroke(app.appearance.liveAccent.opacity(0.45 - Double(ring) * 0.1), lineWidth: 2)
                    .frame(width: CGFloat(36 + ring * 22), height: CGFloat(36 + ring * 22))
            }
            Circle()
                .fill(app.appearance.liveAccent.gradient)
                .frame(width: 18, height: 18)
        }
    }
}

struct SettingsConstellationGraphic: View {
    @Environment(AppEnvironment.self) private var app

    private let points: [CGPoint] = [
        .init(x: 0.18, y: 0.62), .init(x: 0.32, y: 0.28), .init(x: 0.48, y: 0.55),
        .init(x: 0.62, y: 0.22), .init(x: 0.78, y: 0.48), .init(x: 0.88, y: 0.72)
    ]

    var body: some View {
        GeometryReader { geo in
            let mapped = points.map { CGPoint(x: $0.x * geo.size.width, y: $0.y * geo.size.height) }
            Path { path in
                guard let first = mapped.first else { return }
                path.move(to: first)
                for point in mapped.dropFirst() { path.addLine(to: point) }
            }
            .stroke(app.appearance.liveAccent.opacity(0.35), style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
            ForEach(Array(mapped.enumerated()), id: \.offset) { _, point in
                Circle()
                    .fill(app.appearance.liveAccent)
                    .frame(width: 8, height: 8)
                    .position(point)
                    .shadow(color: app.appearance.liveAccent.opacity(0.4), radius: 4)
            }
        }
        .padding(16)
    }
}

struct SettingsMeterGraphic: View {
    @Environment(AppEnvironment.self) private var app
    var progress: CGFloat = 0.62

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.primary.opacity(0.08), lineWidth: 12)
                .frame(width: 84, height: 84)
            Circle()
                .trim(from: 0, to: progress)
                .stroke(
                    AngularGradient(
                        colors: [app.appearance.liveAccent.opacity(0.35), app.appearance.liveAccent],
                        center: .center
                    ),
                    style: StrokeStyle(lineWidth: 12, lineCap: .round)
                )
                .frame(width: 84, height: 84)
                .rotationEffect(.degrees(-90))
            VStack(spacing: 2) {
                Text("\(Int(progress * 100))")
                    .font(.title3.weight(.bold).monospacedDigit())
                Text("%")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

struct SettingsFilmstripGraphic: View {
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        HStack(spacing: 8) {
            ForEach(0..<5, id: \.self) { index in
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(app.appearance.liveAccent.opacity(0.18 + Double(index) * 0.08))
                    .frame(width: 52, height: 72)
                    .overlay(alignment: .bottom) {
                        Capsule()
                            .fill(.white.opacity(0.55))
                            .frame(width: 18, height: 4)
                            .padding(.bottom, 8)
                    }
            }
        }
        .padding(.horizontal, 12)
    }
}

struct SettingsOrbitGraphic: View {
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        ZStack {
            Circle()
                .stroke(app.appearance.liveAccent.opacity(0.2), lineWidth: 1)
                .frame(width: 88, height: 88)
            Circle()
                .stroke(app.appearance.liveAccent.opacity(0.28), lineWidth: 1)
                .frame(width: 56, height: 56)
            Circle()
                .fill(app.appearance.liveAccent)
                .frame(width: 14, height: 14)
            ForEach(0..<3, id: \.self) { index in
                Circle()
                    .fill(app.appearance.liveAccent.opacity(0.8))
                    .frame(width: 8, height: 8)
                    .offset(y: index == 0 ? -44 : (index == 1 ? -28 : 0))
                    .offset(x: index == 2 ? 44 : 0)
                    .rotationEffect(.degrees(Double(index) * 40))
            }
        }
    }
}

struct SettingsTileGridGraphic: View {
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
            ForEach(0..<8, id: \.self) { index in
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(app.appearance.liveAccent.opacity(index.isMultiple(of: 3) ? 0.4 : 0.16))
                    .frame(height: 36)
            }
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 18)
    }
}

struct SettingsPulseGraphic: View {
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        GeometryReader { geo in
            Path { path in
                let midY = geo.size.height * 0.55
                path.move(to: CGPoint(x: 0, y: midY))
                var x: CGFloat = 0
                var up = true
                while x < geo.size.width {
                    let peak = midY + (up ? -28 : 28)
                    path.addQuadCurve(
                        to: CGPoint(x: x + 28, y: midY),
                        control: CGPoint(x: x + 14, y: peak)
                    )
                    x += 28
                    up.toggle()
                }
            }
            .stroke(app.appearance.liveAccent, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
            .shadow(color: app.appearance.liveAccent.opacity(0.35), radius: 6)
        }
        .padding(.horizontal, 16)
    }
}

struct SettingsStatChip: View {
    var label: String
    var value: String
    var symbol: String
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .foregroundStyle(.primary)
                .frame(width: 28, height: 28)
                .background(app.appearance.liveAccent.opacity(0.12), in: Circle())
            VStack(alignment: .leading, spacing: 1) {
                Text(value).font(.headline.monospacedDigit())
                Text(label).font(.caption2).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .settingsThemeSurface(radius: 16)
    }
}

struct SettingsRadarGraphic: View {
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        ModulaRadarScope(tint: app.appearance.liveAccent, energy: 0.8)
            .frame(width: 112, height: 112)
    }
}

/// Vector radar kept for previews and catalog comparisons.
struct SettingsStaticRadarGraphic: View {
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        ZStack {
            ForEach(0..<3, id: \.self) { ring in
                Circle()
                    .stroke(app.appearance.liveAccent.opacity(0.2), lineWidth: 1)
                    .frame(width: CGFloat(40 + ring * 28), height: CGFloat(40 + ring * 28))
            }
            Path { path in
                path.move(to: .init(x: 60, y: 60))
                path.addLine(to: .init(x: 60, y: 18))
                path.addLine(to: .init(x: 92, y: 42))
                path.closeSubpath()
            }
            .fill(app.appearance.liveAccent.opacity(0.28))
            .frame(width: 120, height: 120)
            Circle()
                .fill(app.appearance.liveAccent)
                .frame(width: 8, height: 8)
        }
        .frame(width: 120, height: 120)
    }
}

struct SettingsCardStackGraphic: View {
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        ZStack {
            ForEach(0..<3, id: \.self) { index in
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(app.appearance.liveAccent.opacity(0.18 + Double(index) * 0.12))
                    .frame(width: 150 - CGFloat(index) * 12, height: 78)
                    .offset(y: CGFloat(index) * -10)
                    .rotationEffect(.degrees(Double(index) * -4))
            }
        }
        .padding(.top, 18)
    }
}

struct SettingsRibbonGraphic: View {
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        HStack(spacing: 0) {
            ForEach(0..<7, id: \.self) { index in
                Capsule()
                    .fill(app.appearance.liveAccent.opacity(0.2 + Double(index % 3) * 0.18))
                    .frame(width: 18, height: CGFloat(28 + (index % 4) * 14))
                    .rotationEffect(.degrees(-18))
                    .offset(y: index.isMultiple(of: 2) ? -6 : 8)
            }
        }
        .padding(.horizontal, 24)
    }
}

struct SettingsBadgesGraphic: View {
    @Environment(AppEnvironment.self) private var app
    private let symbols = ["star.fill", "flame.fill", "bolt.fill", "heart.fill", "leaf.fill"]

    var body: some View {
        HStack(spacing: 14) {
            ForEach(Array(symbols.enumerated()), id: \.offset) { index, symbol in
                ZStack {
                    Circle()
                        .fill(app.appearance.liveAccent.opacity(0.16 + Double(index) * 0.06))
                        .frame(width: 44, height: 44)
                    Image(systemName: symbol)
                        .foregroundStyle(.primary)
                }
                .offset(y: index.isMultiple(of: 2) ? -8 : 10)
            }
        }
    }
}


/// Human-readable label for a raw enum value ("reduceMotion" -> "Reduce
/// Motion", "oled" -> "OLED") instead of `rawValue.capitalized`.
func settingsDisplayTitle(_ raw: String) -> String {
    let special: [String: String] = ["oled": "OLED", "ui": "UI", "ai": "AI", "id": "ID"]
    if let match = special[raw.lowercased()] { return match }
    var words: [String] = []
    var current = ""
    for character in raw {
        if character == "_" || character == "-" || character == " " {
            if !current.isEmpty { words.append(current); current = "" }
        } else if character.isUppercase, !current.isEmpty {
            words.append(current); current = String(character)
        } else {
            current.append(character)
        }
    }
    if !current.isEmpty { words.append(current) }
    return words.map { special[$0.lowercased()] ?? ($0.prefix(1).uppercased() + $0.dropFirst()) }.joined(separator: " ")
}


/// iOS-Settings-style coloured rounded-square icon tile.
struct SettingsIconTile: View {
    let symbol: String
    var size: CGFloat = 30
    @Environment(\.colorScheme) private var scheme

    static func color(for symbol: String) -> Color {
        let map: [(String, Color)] = [
            ("person", .blue), ("lock", .gray), ("faceid", .green), ("hand.raised", .blue), ("shield", .indigo),
            ("bell", .red), ("moon", .indigo), ("paintpalette", .cyan), ("accessibility", .blue), ("globe", .blue),
            ("pawprint", .orange), ("bubble", .green), ("photo", .pink), ("speaker", .pink), ("rectangle.stack", .orange),
            ("internaldrive", .gray), ("battery", .green), ("network", .blue), ("shippingbox", .brown), ("sparkles", .purple),
            ("questionmark", .blue), ("info", .gray), ("hammer", .gray), ("brain", .purple), ("slider", .gray),
            ("hand.draw", .teal), ("keyboard", .gray), ("magnifyingglass", .gray), ("square.and.arrow.up", .blue),
            ("nosign", .red), ("key", .gray), ("trash", .red), ("envelope", .blue), ("at", .teal), ("laptop", .gray),
            ("eye", .indigo), ("timer", .orange), ("clock", .orange), ("circle.grid", .blue), ("number", .blue),
            ("circle.circle", .purple), ("atom", .purple), ("scope", .purple), ("hand.tap", .pink), ("iphone.radiowaves", .pink),
            ("waveform", .pink), ("arrow.triangle.2.circlepath", .teal), ("phone", .green), ("app", .blue), ("calendar", .red),
            ("photo", .pink), ("wand", .purple), ("textformat", .gray), ("signature", .indigo), ("location", .blue),
            ("heart", .pink), ("star", .orange), ("flag", .orange), ("link", .blue), ("qrcode", .gray), ("iphone", .gray),
        ]
        if let hit = map.first(where: { symbol.hasPrefix($0.0) || symbol.contains($0.0) })?.1 { return hit }
        // Never fall back to the tint (root `.tint(.primary)` made it a white tile under a white glyph).
        let palette: [Color] = [.blue, .indigo, .purple, .teal, .orange, .green, .pink, .cyan]
        let seed = symbol.unicodeScalars.reduce(0) { $0 &+ Int($1.value) }
        return palette[abs(seed) % palette.count]
    }

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.5, weight: .semibold))
            .foregroundStyle(SettingsTileContrast.glyph(on: Self.color(for: symbol), scheme: scheme))
            .frame(width: size, height: size)
            .background(Self.color(for: symbol).gradient, in: RoundedRectangle(cornerRadius: size * 0.24, style: .continuous))
            .accessibilityHidden(true)
    }
}

/// 52pt row: tile · title (+ optional subtitle) · value · chevron.
struct SettingsTileRow: View {
    var title: String
    var subtitle: String? = nil
    var value: String? = nil
    var symbol: String
    var showsChevron = true
    /// Round 25: search text to bold inside the title (Settings search results).
    var highlight: String? = nil
    var action: () -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Button {
            HapticEngine.shared.play(.selection)
            action()
        } label: {
            HStack(spacing: 12) {
                SettingsIconTile(symbol: symbol)
                // Find 665: the value used to be squeezed to one truncated
                // line beside the title at every size. At accessibility
                // sizes the same views stack and the value is read whole;
                // the tile and chevron stay where they were.
                ModulaAdaptiveRow {
                    VStack(alignment: .leading, spacing: 1) {
                        // Round 23: wraps instead of shrinking / truncating.
                        Text(highlight.map { ModulaSearchHighlight.attributed(title, query: $0) } ?? AttributedString(title))
                            .foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
                        if let subtitle, !subtitle.isEmpty {
                            Text(subtitle).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if let value, !value.isEmpty {
                        Spacer(minLength: 8)
                        Text(value).foregroundStyle(.secondary)
                            .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                            .truncationMode(.middle)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.trailing, showsChevron ? 4 : 0)
                    }
                }
                if showsChevron {
                    Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                }
            }
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(ModulaRowPressStyle(nudgesChevron: showsChevron))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

/// 52pt toggle row with a tile; standard-size system switch.
struct SettingsTileToggle: View {
    var title: String
    var subtitle: String? = nil
    var symbol: String
    @Binding var isOn: Bool
    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(spacing: 12) {
                SettingsIconTile(symbol: symbol)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).fixedSize(horizontal: false, vertical: true)
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle).font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .toggleStyle(SettingsHapticToggleStyle())
        .frame(minHeight: 52)
    }
}

/// The grouped Settings card. The name is history: it is the opaque
/// theme surface now, not glass (see `SettingsThemeSurfaceModifier`).
struct SettingsGlassCard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) { content }
            .padding(.horizontal, 14)
            .padding(.vertical, 2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .settingsThemeSurface()
    }
}

/// Compact identity row: avatar · name / handle · chevron (opens profile edit).
struct SettingsProfileHeaderRow: View {
    var name: String
    var handle: String?
    var initials: String
    var avatarURL: URL?
    var action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                ModulaAvatar(initials: initials, url: avatarURL, size: 56)
                VStack(alignment: .leading, spacing: 2) {
                    Text(name).font(.title3.weight(.semibold)).foregroundStyle(.primary).lineLimit(1).minimumScaleFactor(0.75)
                    Text(handle.map { "\($0) · Edit identity" } ?? "Sign in").font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(14)
            .contentShape(Rectangle())
            .settingsThemeSurface()
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("settings.identity.row")
    }
}

/// Bottom clearance for every Settings page (tab bar + home indicator + floating buttons).
enum SettingsInsets {
    static let bottom: CGFloat = 120
}

/// Gestures + Typing + Search + Sharing + Photos + Focus: six thin pages folded into one.
/// Same storage keys as the old pages. The composer-tool-swipe toggle is not shown:
/// no composer behaviour ever read it, and it was removed entirely in the no-fakes pass.
struct GeneralBehaviourSettingsPage: View {
    @Environment(AppEnvironment.self) private var app
    @AppStorage("settings.gestures.edgeBack") private var edgeBack = true
    @AppStorage("settings.gestures.shakeUndo") private var shakeUndo = false
    /// Live readers: `ModulaPreferences.doubleTapToLike` gates double-tap-to-like in
    /// PostComponents / ImmersivePostCard / ReelViewer; `swipeToReply` gates the chat
    /// swipe-to-reply gesture in MessagesViews. Both toggles used to live only in the
    /// unreachable `GesturesSettingsHost`, so they could not be changed in the app.
    @AppStorage("settings.gestures.doubleTapLike") private var doubleTapLike = true
    @AppStorage("settings.gestures.swipeReply") private var swipeReply = true
    /// Live reader: `ModulaPullActionsModifier` drops the Search slot from
    /// the pull-down chooser when this is off. The visible search controls
    /// are never affected.
    @AppStorage("settings.gestures.pullToSearch") private var pullToSearch = true
    @AppStorage("chat.screenEffects") private var chatScreenEffects = true
    @AppStorage(ModulaKeepAwake.reelsKey) private var keepAwakeReels = false
    @AppStorage(ModulaKeepAwake.readerKey) private var keepAwakeReader = false
    /// Double-tap a chat bubble to react with this ("" = your most recent reaction).
    @AppStorage("messages.doubleTapReaction") private var doubleTapReaction = ""
    @AppStorage(InboxSwipeAction.storageKey) private var inboxSwipe = InboxSwipeAction.readToggle.rawValue
    @AppStorage(InboxSwipeAction.trailingKey) private var inboxSwipeLeft = ""
    /// Gesture Navigation (Profile side sheet, sidebar mirror, Modules Dock). Same key
    /// Labs binds, so this is the same switch, on the page its name belongs to.
    @AppStorage(SpatialNavigationFeature.enabledKey) private var gestureNavigation = SpatialNavigationFeature.defaultValue
    /// Same key `PostSwipeActions` reads (`gestures.postSwipeActions`, no
    /// `settings.` prefix): the toggle and the feed read one stored value.
    @AppStorage("gestures.postSwipeActions") private var postSwipeActions = true
    @AppStorage("settings.keyboard.periodShortcut") private var autocorrect = true
    @AppStorage("settings.keyboard.capsLock") private var autoCaps = true
    @AppStorage(ModulaPreferences.Key.modulaKeyboard) private var modulaKeyboard = false
    @AppStorage(ModulaPreferences.Key.keyboardLanguage) private var keyboardLanguage = "en"
    @State private var learnedCleared = false
    @AppStorage("settings.finder.includeModules") private var includeModules = true
    @AppStorage("settings.finder.peopleFirst") private var peopleFirst = false
    @AppStorage("settings.sharing.includeHandle") private var includeHandle = true
    @AppStorage("settings.sharing.preferNativeSheet") private var preferNative = true
    @AppStorage("settings.sharing.copyAsLink") private var copyAsLink = false
    @AppStorage("settings.photos.autoSaveStories") private var autoSaveStories = false
    @AppStorage("settings.photos.limitedLibraryHint") private var limitedHint = true
    @AppStorage("settings.focus.hideBadges") private var hideBadges = false
    @AppStorage("settings.focus.dimActivity") private var dimActivity = true
    @AppStorage("settings.focus.allowMentions") private var allowMentions = true
    /// Find 241: only these two choices are stored, locally. Elapsed
    /// time is in memory only and never becomes usage history.
    @AppStorage(BreakReminderSettings.enabledKey) private var breakReminderEnabled = false
    @AppStorage(BreakReminderSettings.intervalMinutesKey)
    private var breakReminderMinutes = BreakReminderSettings.defaultIntervalMinutes
    /// The shared edge notch reel -- the Product Hub's districts and
    /// the Moliboo home's modes read the same stored values, because
    /// which hand a person uses is theirs, not a screen's.
    @AppStorage(ProductHubSpinePreferences.sideKey) private var hubSpineSide = ProductHubSpineSide.right.rawValue
    @AppStorage(ProductHubSpinePreferences.hapticsKey) private var hubSpineHaptics = true
    @AppStorage(ProductHubSpinePreferences.soundsKey) private var hubSpineSounds = true

    var body: some View {
        SettingsScrollCanvas {
            SettingsHeroBanner(
                title: "Gestures, Typing & Sharing",
                subtitle: gestureNavigation
                    ? "Shortcuts for moving around Modula. Gesture Navigation is on."
                    : "Shortcuts for moving around Modula. Gesture Navigation is off.",
                symbol: "hand.draw.fill", showsTitle: false)
            SettingsGroup(title: "Gestures", anchor: "behaviour.gestures") {
                SettingsTileToggle(title: "Gesture Navigation", symbol: "hand.draw.fill", isOn: $gestureNavigation)
                    .accessibilityIdentifier("settings.gestures.spatial")
                    .onChange(of: gestureNavigation) { _, on in
                        // Off: whatever layer is up goes away; Profile goes back to a tab.
                        if !on { app.navigation.spatial.close() }
                        HapticEngine.shared.play(.selection)
                    }
                SettingsDivider()
                SettingsTileToggle(title: "Edge swipe to go back", symbol: "hand.draw.fill", isOn: $edgeBack).settingsAnchor("gestures.edgeBack")
                SettingsDivider()
                SettingsTileToggle(title: "Pull down and slide for Search", symbol: "magnifyingglass", isOn: $pullToSearch)
                    .accessibilityIdentifier("settings.gestures.pullToSearch")
                SettingsDivider()
                HStack(spacing: 12) {
                    SettingsIconTile(symbol: "square.grid.2x2")
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Edge reel")
                        Text("Product Hub · Moliboo modes")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Picker("Edge reel", selection: $hubSpineSide) {
                        ForEach(ProductHubSpineSide.allCases) { Text($0.title).tag($0.rawValue) }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                }
                .frame(minHeight: 52)
                .accessibilityIdentifier("settings.gestures.hubSpine")
                SettingsDivider()
                SettingsTileToggle(title: "Edge reel haptics", symbol: "iphone.radiowaves.left.and.right", isOn: $hubSpineHaptics)
                    .accessibilityIdentifier("settings.gestures.hubSpineHaptics")
                SettingsDivider()
                SettingsTileToggle(title: "Edge reel sounds", symbol: "speaker.wave.2.fill", isOn: $hubSpineSounds)
                    .accessibilityIdentifier("settings.gestures.hubSpineSounds")
                SettingsDivider()
                SettingsTileToggle(title: "Shake to undo", symbol: "iphone.radiowaves.left.and.right", isOn: $shakeUndo).settingsAnchor("settings.gestures.shakeUndo")
                SettingsDivider()
                SettingsTileToggle(title: "Swipe posts to save or share", symbol: "arrow.left.arrow.right", isOn: $postSwipeActions).settingsAnchor("gestures.postSwipeActions")
                SettingsDivider()
                SettingsTileToggle(title: "Double-tap to like", symbol: "heart.fill", isOn: $doubleTapLike).settingsAnchor("settings.gestures.doubleTapLike")
                SettingsDivider()
                SettingsTileToggle(title: "Swipe to reply in chats", symbol: "arrowshape.turn.up.left.fill", isOn: $swipeReply).settingsAnchor("settings.gestures.swipeReply")
                SettingsDivider()
                SettingsTileToggle(title: "Chat screen effects", symbol: "sparkles", isOn: $chatScreenEffects)
                SettingsDivider()
                SettingsTileToggle(title: "Keep screen on in Reels", symbol: "play.rectangle.fill", isOn: $keepAwakeReels)
                    .accessibilityIdentifier("settings.keepAwake.reels")
                SettingsDivider()
                SettingsTileToggle(title: "Keep screen on in Reader", symbol: "book.fill", isOn: $keepAwakeReader)
                    .accessibilityIdentifier("settings.keepAwake.reader")
            }
            SettingsGroup(title: "Chat Swipes & Reactions") {
                HStack(spacing: 12) {
                    SettingsIconTile(symbol: "face.smiling")
                    Text("Double-tap reaction in chats")
                    Spacer()
                    Picker("Double-tap reaction in chats", selection: $doubleTapReaction) {
                        Text("Last used").tag("")
                        ForEach(["❤️", "👍", "😂", "😮", "😢", "🔥", "🙏", "👀"], id: \.self) { Text($0).tag($0) }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                }
                .frame(minHeight: 52)
                .accessibilityIdentifier("settings.gestures.doubleTapReaction")
                SettingsDivider()
                HStack(spacing: 12) {
                    SettingsIconTile(symbol: "arrow.right")
                    Text("Swipe right on a chat")
                    Spacer()
                    Picker("Swipe right on a chat", selection: $inboxSwipe) {
                        ForEach(InboxSwipeAction.allCases) { Label($0.title, systemImage: $0.symbol).tag($0.rawValue) }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                }
                .frame(minHeight: 52)
                .accessibilityIdentifier("settings.gestures.inboxSwipe")
                SettingsDivider()
                HStack(spacing: 12) {
                    SettingsIconTile(symbol: "arrow.left")
                    Text("Swipe left on a chat")
                    Spacer()
                    Picker("Swipe left on a chat", selection: $inboxSwipeLeft) {
                        Label("Pin, Archive, Mute", systemImage: "square.stack").tag("")
                        ForEach(InboxSwipeAction.allCases) { Label("\($0.title) first", systemImage: $0.symbol).tag($0.rawValue) }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                }
                .frame(minHeight: 52)
                .accessibilityIdentifier("settings.gestures.inboxSwipeLeft")
            }
            SettingsGroup(title: "Typing", anchor: "behaviour.typing") {
                SettingsTileToggle(title: "Autocorrect in composers", symbol: "keyboard", isOn: $autocorrect).settingsAnchor("settings.keyboard.periodShortcut")
                SettingsDivider()
                SettingsTileToggle(title: "Auto-capitalise sentences", symbol: "textformat", isOn: $autoCaps).settingsAnchor("settings.keyboard.capsLock")
                SettingsDivider()
                SettingsTileToggle(title: "modula keyboard", symbol: "keyboard.fill", isOn: $modulaKeyboard)
                    .settingsAnchor("settings.keyboard.modulaKeyboard")
                    .accessibilityIdentifier("settings.keyboard.modulaKeyboard")
                Text("Our keyboard inside chats, posts, comments and In-Mail, in English and Română, with ă â î ș ț in the strip and on long press, and a space bar you can hold and drag to move the cursor. The Apple keyboard is always one tap away inside it, and password, payment, email and handle fields never use it. Suggestions come from the system spell checker and words learned only on this device — not Apple's autocorrect, and no swipe typing or dictation in the keyboard itself. Nothing you type is logged or sent anywhere.")
                    .font(.caption).foregroundStyle(.secondary)
                if modulaKeyboard {
                    SettingsDivider()
                    HStack(spacing: 12) {
                        SettingsIconTile(symbol: "globe")
                        Text("Keyboard language")
                        Spacer()
                        Picker("Keyboard language", selection: $keyboardLanguage) {
                            ForEach(ModulaKeyboardLanguage.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                    }
                    .frame(minHeight: 52)
                    .accessibilityIdentifier("settings.keyboard.language")
                    SettingsDivider()
                    Button(learnedCleared ? "Learned words cleared" : "Clear learned words", role: .destructive) {
                        ModulaKeyboardLearnedWords().clear(
                            identity: ModulaRecordingIdentity.key(accountId: app.auth.account?.accountId, actingActorId: app.actingActor.actingActorId))
                        learnedCleared = true
                    }
                    .frame(minHeight: 52)
                    .accessibilityIdentifier("settings.keyboard.clearLearned")
                }
            }
            shortcutList
            SettingsGroup(title: "Search", anchor: "behaviour.search") {
                SettingsTileToggle(title: "Include modules in results", symbol: "magnifyingglass", isOn: $includeModules).settingsAnchor("settings.finder.includeModules")
                SettingsDivider()
                SettingsTileToggle(title: "Show people first", symbol: "person.2.fill", isOn: $peopleFirst).settingsAnchor("settings.finder.peopleFirst")
            }
            SettingsGroup(title: "Sharing", anchor: "behaviour.sharing") {
                SettingsTileToggle(title: "Use the system share sheet", symbol: "square.and.arrow.up", isOn: $preferNative).settingsAnchor("sharing.sheet")
                SettingsDivider()
                SettingsTileToggle(title: "Include @handle in share text", symbol: "at", isOn: $includeHandle).settingsAnchor("settings.sharing.includeHandle")
                SettingsDivider()
                SettingsTileToggle(title: "Copy link instead of opening sheet", symbol: "link", isOn: $copyAsLink).settingsAnchor("settings.sharing.copyAsLink")
            }
            SettingsGroup(title: "Photos", anchor: "behaviour.photos") {
                SettingsTileToggle(title: "Save Stories you post to Photos", symbol: "photo.fill", isOn: $autoSaveStories).settingsAnchor("settings.photos.autoSaveStories")
                SettingsDivider()
                SettingsTileToggle(title: "Explain photo access in the composer", symbol: "photo.badge.exclamationmark", isOn: $limitedHint).settingsAnchor("settings.photos.limitedLibraryHint")
            }
            SettingsGroup(title: "Break Reminder",
                          subtitle: "Off unless you turn it on. Time counts only while Modula is active in the foreground and unlocked; leaving for 5 minutes or more resets the stretch, and shorter absences pause it without counting. Elapsed time stays in memory on this device — there is no daily total, history, notification, or server record.",
                          anchor: "behaviour.breakReminder") {
                SettingsTileToggle(title: "Remind me to take a break", symbol: "cup.and.saucer.fill", isOn: $breakReminderEnabled)
                    .accessibilityIdentifier("settings.breakReminder.enabled")
                if breakReminderEnabled {
                    SettingsDivider()
                    HStack(spacing: 12) {
                        SettingsIconTile(symbol: "clock.fill")
                        Text("After continuous use")
                        Spacer()
                        Picker("After continuous use", selection: Binding(
                            get: { BreakReminderSettings.validatedIntervalMinutes(breakReminderMinutes) },
                            set: { breakReminderMinutes = $0 }
                        )) {
                            ForEach(BreakReminderSettings.intervalChoices, id: \.self) {
                                Text("\($0) minutes").tag($0)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                    }
                    .frame(minHeight: 52)
                    .accessibilityIdentifier("settings.breakReminder.interval")
                }
            }
            SettingsGroup(title: "During iOS Focus", anchor: "behaviour.focus") {
                SettingsTileToggle(title: "Hide tab badges", symbol: "moon.fill", isOn: $hideBadges).settingsAnchor("settings.focus.hideBadges")
                SettingsDivider()
                SettingsTileToggle(title: "Dim Activity", symbol: "moon.stars.fill", isOn: $dimActivity).settingsAnchor("focus.dimActivity")
                SettingsDivider()
                SettingsTileToggle(title: "Still allow @mentions", symbol: "at.badge.plus", isOn: $allowMentions).settingsAnchor("settings.focus.allowMentions")
            }
        }
        .navigationTitle("Gestures, Typing & Sharing")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("settings.general-behaviour")
    }
}

extension GeneralBehaviourSettingsPage {
    /// Find 247, on the reachable page: SettingsDestinationHost
    /// routes .keyboard (with .gestures/.finder/.sharing/.photos/
    /// .focus) to GeneralBehaviourSettingsPage, and the Keyboard
    /// registry item anchors to behaviour.typing, the Typing group
    /// this list follows. KeyboardSettingsHost is unreachable and
    /// holds no copy of it. Read-only, rendered from the same
    /// registry the shortcuts are registered from — there is no
    /// second list to drift, and only what the code selects for
    /// the reported idiom is shown (tab and Go chords take the
    /// .pad Commands route). Remapping is not offered; Gestures
    /// remapping is a separate thing.
    @ViewBuilder
    private var shortcutList: some View {
        let listed = ModulaShortcutRegistry.listedEntries(
            tabTitles: app.navigation.visibleTabs.map(\.title),
            filterTitles: ConversationListView.InboxFilter.allCases.prefix(4).map(\.title),
            isPad: ModulaShortcutRegistry.isPad)
        ForEach(ModulaShortcutScope.allCases, id: \.self) { scope in
            let scoped = listed.filter { $0.scope == scope }
            if !scoped.isEmpty {
                SettingsGroup(title: "Shortcuts — \(scope.title)",
                              subtitle: scope == .global
                                  ? "With a hardware keyboard. Where a screen below uses the same keys — ⌘F in the browser or a chat, ⌘N in Chats — that screen wins while it is open, and the shortcut here applies everywhere else. Standard text editing (⌘C, ⌘V, ⌘X, ⌘Z, ⌘A) is iOS's and is never taken over. In video, reels and stories, Space and the arrow keys control playback; Escape closes panels."
                                  : nil) {
                    VStack(spacing: 0) {
                        ForEach(Array(scoped.enumerated()), id: \.element.id) { index, entry in
                            if index > 0 { SettingsDivider() }
                            HStack(spacing: 12) {
                                Text(entry.title)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Text(entry.chord.display)
                                    .font(.body.monospaced().weight(.semibold))
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
            }
        }
    }
}

/// Battery, data and network folded into one page (same keys), under the
/// one name the root and the registry use: Battery & Data (S12).
struct BatteryNetworkSettingsPage: View {
    @AppStorage("settings.battery.dataSaver") private var dataSaver = false
    @AppStorage("settings.battery.reduceMotionExtra") private var reduceMotionExtra = false
    @AppStorage("settings.battery.pauseAutoplayOnLowPower") private var pauseAutoplay = true
    @AppStorage("settings.network.preferWiFiUploads") private var preferWiFi = true
    @AppStorage("settings.network.preloadMedia") private var preload = true
    @AppStorage("settings.network.autoplayCellular") private var autoplayCellular = true
    @AppStorage("settings.network.autoplayVideos") private var autoplayVideos = true
    @AppStorage("settings.network.downloadsWiFiOnly") private var downloadsWiFiOnly = false
    @AppStorage("settings.media.videoQuality") private var videoQuality = "auto"

    var body: some View {
        SettingsScrollCanvas {
            SettingsHeroBanner(
                title: SettingsBatteryDataSummary.title,
                subtitle: SettingsBatteryDataSummary.subtitle(
                    dataSaver: dataSaver, pauseAutoplayOnLowPower: pauseAutoplay) + ".",
                symbol: "battery.100.bolt", showsTitle: false)
            SettingsGroup(title: "Power and data") {
                SettingsTileToggle(title: "Data saver", symbol: "battery.100.bolt", isOn: $dataSaver).settingsAnchor("battery.dataSaver")
                SettingsDivider()
                SettingsTileToggle(title: "Pause autoplay in Low Power Mode", symbol: "bolt.slash.fill", isOn: $pauseAutoplay).settingsAnchor("battery.lowPower")
                SettingsDivider()
                SettingsTileToggle(title: "Extra motion reduction", symbol: "waveform.path", isOn: $reduceMotionExtra).settingsAnchor("settings.battery.reduceMotionExtra")
            }
            SettingsGroup(title: "Network", subtitle: "Uploads over 25 MB wait for Wi‑Fi on cellular or Low Data Mode.", anchor: "battery.network") {
                SettingsTileToggle(title: "Prefer Wi‑Fi for large uploads", symbol: "network", isOn: $preferWiFi).settingsAnchor("settings.network.preferWiFiUploads")
                SettingsDivider()
                SettingsTileToggle(title: "Preload feed media", symbol: "arrow.down.circle.fill", isOn: $preload).settingsAnchor("settings.network.preloadMedia")
                SettingsDivider()
                SettingsTileToggle(title: "Autoplay videos on cellular", symbol: "play.rectangle.on.rectangle", isOn: $autoplayCellular)
                    .settingsAnchor("network.autoplayCellular")
                SettingsDivider()
                SettingsTileToggle(title: "Autoplay feed videos", subtitle: "Off means nothing starts on its own; tapping still plays. A reel or story you open still plays.", symbol: "play.circle", isOn: $autoplayVideos).settingsAnchor("settings.network.autoplayVideos")
                SettingsDivider()
                SettingsTileToggle(title: "Downloads on Wi-Fi only", subtitle: "A download on a metered connection does not start, and says why. Nothing is queued to fetch later on its own. Files already on this device always open.", symbol: "wifi", isOn: $downloadsWiFiOnly).settingsAnchor("settings.network.downloadsWiFiOnly")
                SettingsDivider()
                Picker("Video quality", selection: $videoQuality) {
                    Text("Auto").tag("auto")
                    Text("Data saver").tag("saver")
                    Text("High").tag("high")
                }
                .frame(minHeight: 52)
                .settingsAnchor("settings.media.videoQuality")
            }
            // Find 421: no invented number. Posts carry one video file and
            // no rendition sizes, so an hourly estimate would be a guess
            // dressed as a fact; the real size is shown where it is known.
            SettingsGroup(title: "About these controls") {
                Text("These are this device's choices, not an identity's: the network and the battery are the phone's, so they stay when you switch identity and are not sent to the server. No data-use estimate is shown, because posts do not carry rendition sizes and a guess would be wrong. When the server sends a video's real size, it is shown on the video before you tap it. Video quality caps an adaptive stream; a single-file video has no smaller version to choose.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 10)
            }
        }
        .navigationTitle(SettingsBatteryDataSummary.title)
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("settings.battery-network")
    }
}

/// Privacy, Glass Privacy (debug), Blocked, Security, App Lock and Face ID on one page.
struct PrivacySafetySettingsPage: View {
    @AppStorage("modula.lock.backdrop") private var lockBackdrop = "aurora"
    @Environment(AppEnvironment.self) private var app
    @State private var choosesLockKind = false
    @State private var showsSetup = false
    @State private var showsChange = false
    @State private var confirmSignOutReset = false
    @State private var setupMethod: AppLockMethod?

    var body: some View {
        let lock = app.appLock
        SettingsScrollCanvas {
            SettingsHeroBanner(
                title: "Privacy & Security",
                subtitle: lock.enabled
                    ? "App Lock is on for this iPhone. Who can reach you, and what this device keeps private."
                    : "App Lock is off. Who can reach you, and what this device keeps private.",
                symbol: "lock.shield.fill", showsTitle: false)
            SettingsGroup(title: "Privacy", subtitle: "Your email and phone number are never shown on your identity.", anchor: "privacy.privacy") {
                SettingsTileRow(title: "Blocked Accounts", symbol: "nosign") { app.navigation.open(.settings(.privacy(.blocked))) }
                SettingsDivider()
                SettingsTileRow(title: "Safety & Reporting", subtitle: "Muted words, sensitive content", symbol: ModulaSystemSymbol.validated("shield.checkered", fallback: "shield")) { app.navigation.open(.settings(.safety(.root))) }
                SettingsDivider()
                SettingsTileRow(title: "Export Your Data", symbol: "square.and.arrow.up") { app.navigation.open(.settings(.dataStorage(.export))) }
                SettingsDivider()
                SettingsTileRow(title: "Make a Privacy Request", symbol: "hand.raised.fill") { app.navigation.open(.settings(.help(.contact))) }
            }
            SettingsGroup(title: "Security", subtitle: "App Lock protects the signed-in app on this device. It doesn’t replace account login.") {
                SettingsTileToggle(title: "App Lock", symbol: "lock.fill", isOn: Binding(
                    get: { lock.enabled },
                    set: { value in
                        if value, (try? lock.setEnabled(true)) == nil {
                            choosesLockKind = true
                        } else if !value {
                            try? lock.setEnabled(false)
                            app.refreshLaunchState()
                        }
                    }
                ))
                .accessibilityIdentifier("settings.applock.enable")
                .settingsAnchor("privacy.appLock")
                if lock.enabled, lock.isSlideOnly {
                    SettingsDivider()
                    Label("Slide to unlock is a privacy screen, not security: anyone holding your phone can open Modula. Add a passcode for real protection.", systemImage: "hand.draw")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 10)
                        .accessibilityIdentifier("settings.applock.slide-note")
                }
                if lock.enabled {
                    SettingsDivider()
                    HStack(spacing: 12) {
                        SettingsIconTile(symbol: "timer")
                        Text("Require")
                        Spacer()
                        Picker("Require", selection: Binding(get: { lock.settings.interval }, set: { lock.setInterval($0) })) {
                            ForEach(AppLockInterval.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                    }
                    .frame(minHeight: 52)
                    SettingsDivider()
                    HStack(spacing: 12) {
                        SettingsIconTile(symbol: "photo.artframe")
                        Text("Lock Backdrop")
                        Spacer()
                        Picker("Lock Backdrop", selection: $lockBackdrop) {
                            Text("Aurora").tag("aurora")
                            Text("Spectral Drape").tag("drape")
                            Section("Nature") {
                                Text("Northern Lights").tag("nature.aurora")
                                Text("Starry Night").tag("nature.starry")
                                Text("Snow").tag("nature.snow")
                                Text("Ocean Waves").tag("nature.waves")
                                Text("Fireflies").tag("nature.fireflies")
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .onAppear { if lockBackdrop == "grid" { lockBackdrop = "drape" } }
                    }
                    .frame(minHeight: 52)
                    SettingsDivider()
                    if lock.hasPasscode {
                        SettingsTileRow(title: "Change Passcode", symbol: "key.fill") { showsChange = true }
                    } else {
                        SettingsTileRow(title: "Set Up Passcode", symbol: "key.fill") { showsSetup = true }
                    }
                }
                SettingsDivider()
                SettingsTileToggle(title: "Unlock with \(lock.biometricAvailability.kind.title)",
                                   subtitle: lock.biometricAvailability.isUsable ? nil : lock.biometricAvailability.explanation,
                                   symbol: "faceid", isOn: Binding(
                    get: { lock.settings.biometricsEnabled },
                    set: { lock.setBiometricsEnabled($0) }
                ))
                .disabled(!lock.biometricAvailability.isUsable)
                .settingsAnchor("privacy.biometrics")
                SettingsDivider()
                SettingsTileToggle(title: "Hide in App Switcher", symbol: "eye.slash.fill", isOn: Binding(
                    get: { lock.settings.hideInAppSwitcher },
                    set: { lock.setHideInAppSwitcher($0) }
                ))
                if lock.enabled {
                    SettingsDivider()
                    SettingsTileRow(title: "Lock Now", subtitle: "Lock Modula without leaving the app", symbol: "lock.fill", showsChevron: false) {
                        app.lockNow()
                    }
                    .accessibilityIdentifier("settings.applock.lock-now")
                }
            }
            if lock.enabled {
                SettingsGroup(title: "Unlock Method", subtitle: "Your passcode always works as a backup, so you can’t get locked out.") {
                    ForEach(Array(AppLockMethod.allCases.enumerated()), id: \.element) { offset, method in
                        if offset > 0 { SettingsDivider() }
                        SettingsTileRow(
                            title: method.title,
                            subtitle: method.subtitle,
                            value: lock.settings.method == method ? "On" : (method != .passcode && !lock.hasSecret(for: method) ? "Set Up" : nil),
                            symbol: method.symbol
                        ) {
                            if method == .passcode || lock.hasSecret(for: method) {
                                lock.setMethod(method)
                            } else {
                                setupMethod = method
                            }
                        }
                        .accessibilityIdentifier("settings.applock.method.\(method.rawValue)")
                    }
                    if lock.settings.method != .passcode {
                        SettingsDivider()
                        SettingsTileRow(title: "Change \(lock.settings.method.title)", symbol: "arrow.triangle.2.circlepath") { setupMethod = lock.settings.method }
                    }
                }
                SettingsGroup(title: "Lock Screen") {
                    SettingsTileToggle(title: "Unlock Effects", symbol: "sparkles", isOn: Binding(
                        get: { lock.settings.effectsEnabled }, set: { lock.setEffectsEnabled($0) }))
                    SettingsDivider()
                    SettingsTileToggle(title: "Time & Greeting", symbol: "clock.fill", isOn: Binding(
                        get: { lock.settings.showsGreeting }, set: { lock.setShowsGreeting($0) }))
                    SettingsDivider()
                    HStack(spacing: 12) {
                        SettingsIconTile(symbol: "clock.badge.checkmark")
                        Text("Clock Style")
                        Spacer()
                        Picker("Clock Style", selection: Binding(get: { lock.settings.clockStyle }, set: { lock.setClockStyle($0) })) {
                            ForEach(AppLockClockStyle.allCases, id: \.self) { Text($0.title).tag($0) }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .disabled(!lock.settings.showsGreeting)
                    }
                    .frame(minHeight: 52)
                    SettingsDivider()
                    SettingsTileToggle(title: "Hide Pattern Trail", symbol: "eye.slash", isOn: Binding(
                        get: { lock.settings.hidesPatternTrail }, set: { lock.setHidesPatternTrail($0) }))
                    SettingsDivider()
                    SettingsTileToggle(title: "Lock Haptics", symbol: "iphone.radiowaves.left.and.right", isOn: Binding(
                        get: { lock.settings.hapticsEnabled }, set: { lock.setHapticsEnabled($0) }))
                }
            }
            SettingsGroup(title: "Account security") {
                SettingsTileRow(title: "Password", value: "Reset by email", symbol: "key") { app.navigation.open(.settings(.account(.password))) }
                SettingsDivider()
                SettingsTileRow(title: "Sessions", symbol: "laptopcomputer.and.iphone") { app.navigation.open(.settings(.account(.sessions))) }
            }
            if lock.enabled, !lock.isSlideOnly {
                Button("Forgot Passcode? Sign Out and Reset App Lock", role: .destructive) { confirmSignOutReset = true }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color(uiColor: .systemRed))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
        }
        .confirmationDialog("Turn on App Lock", isPresented: $choosesLockKind, titleVisibility: .visible) {
            Button("Set Up a Passcode") { showsSetup = true }
            Button("Slide to Unlock Only") {
                try? app.appLock.setEnabled(true, allowSlideOnly: true)
                app.refreshLaunchState()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Slide to unlock only is a privacy screen, not security: it hides Modula from glances but anyone with your phone can open it.")
        }
        .navigationTitle("Privacy & Security")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showsSetup) {
            Group {
                ModulaSheet(sizing: .full) {
                    NavigationStack {
                        PasscodeSetupView(title: "App Lock") { passcode in
                            try app.appLock.setPasscode(passcode)
                            try app.appLock.setEnabled(true)
                            app.refreshLaunchState()
                        }
                    }
                }
            }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $showsChange) {
            Group {
                ModulaSheet(sizing: .full) {
                    NavigationStack {
                        PasscodeSetupView(title: "Change Passcode") { passcode in
                            try app.appLock.setPasscode(passcode)
                        }
                    }
                }
            }
            .modulaSheetStyle()
        }
        .sheet(item: $setupMethod) { method in
            Group {
                ModulaSheet(sizing: .full) {
                    NavigationStack {
                        LockSecretSetupView(method: method) { secret in
                            try app.appLock.setAlternativeSecret(secret, for: method)
                        }
                    }
                }
            }
            .modulaSheetStyle()
        }
        .confirmationDialog("Sign out and reset App Lock?", isPresented: $confirmSignOutReset, titleVisibility: .visible) {
            Button("Sign Out and Reset", role: .destructive) {
                Task { await app.performSignOut() }
            }
            Button("Cancel", role: .cancel) {}
        }
        .accessibilityIdentifier("settings.privacy-security")
    }
}

// MARK: - Telegram-style Settings kit (PR L)


/// Telegram "avatar into the Dynamic Island" merge. Rendered as a full-screen,
/// non-interactive overlay that follows the real avatar's on-screen frame; as it
/// nears the island it shrinks, blurs, darkens and joins it as a metaball
/// (blur + alpha threshold in a Canvas). No island → fades into the top edge.
struct IslandAvatarMerge<Avatar: View>: View {
    /// Avatar frame in global (window) coordinates.
    var frame: CGRect
    var reduceMotion: Bool
    @ViewBuilder var avatar: Avatar

    static var safeTop: CGFloat { ProfileFullBleedMetrics.windowSafeAreaTop }
    static var hasIsland: Bool { safeTop >= 58 }

    static func islandRect(width: CGFloat) -> CGRect {
        let h: CGFloat = 37, w: CGFloat = 125
        return CGRect(x: (width - w) / 2, y: max(safeTop - 48, 9), width: w, height: h)
    }

    static func smooth(_ x: CGFloat, _ a: CGFloat, _ b: CGFloat) -> CGFloat {
        let t = min(max((x - a) / (b - a), 0), 1)
        return t * t * (3 - 2 * t)
    }

    /// 0 = avatar at rest · 1 = fully absorbed by the island / top edge.
    static func progress(for frame: CGRect) -> CGFloat {
        guard frame.height > 0 else { return 0 }
        let target = hasIsland ? max(safeTop - 48, 9) + 18.5 : 0
        let range: CGFloat = 190
        let d = frame.midY - target
        return min(max(1 - d / range, 0), 1)
    }

    var body: some View {
        GeometryReader { geo in
            let p = Self.progress(for: frame)
            if p > 0, frame.width > 0 {
                let w = geo.size.width
                let island = Self.islandRect(width: w)
                let targetY = Self.hasIsland ? island.midY : -10
                let cx = frame.midX + (w / 2 - frame.midX) * p
                let cy = max(frame.midY, targetY)
                let size = max(frame.width * (1 - 0.78 * p), 6)
                ZStack {
                    if reduceMotion {
                        avatar
                            .frame(width: frame.width, height: frame.width)
                            .clipShape(Circle())
                            .position(x: frame.midX, y: frame.midY)
                            .opacity(Double(1 - p))
                    } else {
                        if Self.hasIsland, p > 0.3 {
                            // Gooey drop: island capsule + disc, blurred then alpha-thresholded so
                            // they fuse with a soft liquid neck (no hard bridge geometry). Drawn in
                            // pure black so it reads as part of the Dynamic Island.
                            let r = size / 2
                            Canvas { ctx, _ in
                                ctx.addFilter(.alphaThreshold(min: 0.5, color: .black))
                                ctx.addFilter(.blur(radius: 7))
                                ctx.drawLayer { layer in
                                    layer.fill(Capsule(style: .continuous).path(in: island), with: .color(.black))
                                    layer.fill(Path(ellipseIn: CGRect(x: cx - r, y: cy - r, width: size, height: size)), with: .color(.black))
                                }
                            }
                            .opacity(Double(Self.smooth(p, 0.3, 0.55)))
                        }
                        avatar
                            .frame(width: size, height: size)
                            .clipShape(Circle())
                            // The photo dissolves into (or emerges out of) the drop, no dark veil.
                            .opacity(Self.hasIsland ? Double(1 - Self.smooth(p, 0.55, 0.88)) : Double(1 - p))
                            .position(x: cx, y: cy)
                    }
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Solid inset-grouped card (Telegram): ~16pt margins, 11pt radius.
struct TelegramSettingsCard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) { content }
            .padding(.vertical, 3)
            .frame(maxWidth: .infinity, alignment: .leading)
            .settingsThemeSurface(radius: 22)
    }
}

/// Static colour field behind Settings so the glass cards have something to refract.
/// Plain gradients (no blur), drawn once; the cards scroll over it.
struct SettingsAmbientBackdrop: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        let accent = app.appearance.liveAccent
        ZStack {
            ModulaPalette.resolve(app.appearance, scheme: scheme).canvas
            RadialGradient(colors: [accent.opacity(dark ? 0.34 : 0.24), .clear], center: UnitPoint(x: 0.08, y: 0.02), startRadius: 0, endRadius: 440)
            RadialGradient(colors: [Color.purple.opacity(dark ? 0.24 : 0.14), .clear], center: UnitPoint(x: 0.98, y: 0.38), startRadius: 0, endRadius: 400)
            RadialGradient(colors: [Color.teal.opacity(dark ? 0.2 : 0.12), .clear], center: UnitPoint(x: 0.15, y: 0.9), startRadius: 0, endRadius: 380)
        }
        .accessibilityHidden(true)
    }
}

/// Hairline that starts where the row text starts (16 + 30 tile + 14).
struct TelegramDivider: View {
    var body: some View {
        Rectangle()
            .fill(Color(uiColor: .separator))
            .frame(height: 1 / UIScreen.main.scale)
            .padding(.leading, 60)
    }
}

struct TelegramRow: View {
    var title: String
    var symbol: String
    @Environment(\.colorScheme) private var scheme
    var tint: Color
    var value: String? = nil
    var badge: Int? = nil
    var titleColor: Color? = nil
    var action: () -> Void

    var body: some View {
        Button {
            HapticEngine.shared.play(.selection)
            action()
        } label: {
            HStack(spacing: 14) {
                Image(systemName: symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(SettingsTileContrast.glyph(on: tint, scheme: scheme))
                    .shadow(color: .black.opacity(0.18), radius: 0.5, y: 0.5)
                    .frame(width: 30, height: 30)
                    .background {
                        // Lit tile: top-light gradient + a bright hairline rim.
                        let tile = RoundedRectangle(cornerRadius: 8, style: .continuous)
                        tile.fill(LinearGradient(colors: [tint.mix(with: .white, by: 0.24), tint], startPoint: .top, endPoint: .bottom))
                            .overlay(tile.strokeBorder(LinearGradient(colors: [.white.opacity(0.45), .white.opacity(0.05)], startPoint: .top, endPoint: .bottom), lineWidth: 0.7))
                    }
                    .accessibilityHidden(true)
                Text(title)
                    .foregroundStyle(titleColor ?? .primary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                if let badge, badge > 0 {
                    Text(badge > 99 ? "99+" : "\(badge)")
                        .font(.footnote.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .frame(minWidth: 22, minHeight: 22)
                        .background(Color.red, in: Capsule())
                }
                if let value, !value.isEmpty {
                    Text(value).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.75)
                }
                if titleColor == nil {
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(ModulaRowPressStyle(nudgesChevron: titleColor == nil))
        .accessibilityElement(children: .combine)
        .accessibilityValue([value, badge.map { "\($0) new" }].compactMap { $0 }.joined(separator: ", "))
    }
}

/// Full-screen Modula Code: My Code and Scan in one screen (scanner only when signed out).
struct SettingsQRModal: View {
    var initialMode: ModulaCodeMode = .myCode
    var onClose: () -> Void
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        ModulaCodeView(
            subject: app.profile.ownProfile.map(ModulaCodeSubject.init(profile:)),
            initialMode: initialMode,
            onDismiss: onClose
        )
    }
}


/// Row press: a soft highlight inside the glass card instead of no feedback.
/// The one press style for list rows (Settings tiles, Telegram-style rows, `ModulaListRow`):
/// a soft highlight, and an optional 3 pt nudge of the whole row toward its chevron.
struct ModulaRowPressStyle: ButtonStyle {
    var nudgesChevron = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        let calm = ModulaEffectGate.reduceMotion(reduceMotion)
        configuration.label
            .offset(x: nudgesChevron && configuration.isPressed && !calm ? 3 : 0)
            .background(Color.primary.opacity(configuration.isPressed ? 0.08 : 0))
            .animation(calm ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}


/// Readable glyph on a coloured settings tile: white on saturated/dark tiles, black on light ones
/// (e.g. a graphite or yellow accent), so no tile ever shows white-on-white.
enum SettingsTileContrast {
    static func glyph(on tile: Color, scheme: ColorScheme) -> Color {
        let ui = UIColor(tile).resolvedColor(with: UITraitCollection(userInterfaceStyle: scheme == .dark ? .dark : .light))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard ui.getRed(&r, green: &g, blue: &b, alpha: &a) else { return .white }
        let luminance = 0.2126 * r + 0.7152 * g + 0.0722 * b
        return luminance > 0.72 ? .black : .white
    }
}


/// Contrast-checked colours for the Settings hero tile (M07).
///
/// The accent is not a fixed swatch: the custom wheel accepts any opaque colour
/// and `liveAccent` returns it raw, so no single glyph colour can be right, and
/// the old tile made it worse by fading the accent to 0.45 opacity over glass
/// whose colour depends on scheme, content and transparency settings. This
/// palette is opaque and is computed from the accent itself, which is what makes
/// the result provable from source rather than only measurable on a phone:
///
/// - An accent that can carry a white glyph at the 3:1 WCAG non-text level keeps
///   the designed white glyph. Its tile colour is deepened by the smallest mix
///   toward black that reaches the target (4.5:1, or 7:1 under increased
///   contrast); accents already there are left exactly as chosen.
/// - A lighter accent is never muddied into a dark tile. It stays the colour the
///   person picked and takes a black glyph, which is always above 7:1 on this
///   side of the 3:1 boundary, so both targets hold without a second rule.
/// - The gradient only moves away from the glyph (darker under white, lighter
///   under black), component by component, so every point between the two ends
///   sits between their luminances and the weaker end is the tile's worst case.
///
/// Deliberately separate from `SettingsTileContrast`, whose weighted-sRGB
/// threshold serves the small row tiles and is not a WCAG ratio.
enum SettingsHeroContrast {
    /// An opaque sRGB colour, components in 0...1.
    struct RGB: Equatable {
        var red: Double
        var green: Double
        var blue: Double

        static let black = RGB(red: 0, green: 0, blue: 0)
        static let white = RGB(red: 1, green: 1, blue: 1)

        var color: Color { Color(red: red, green: green, blue: blue) }

        /// WCAG relative luminance: linearised sRGB, not weighted sRGB.
        var luminance: Double {
            0.2126 * Self.linear(red) + 0.7152 * Self.linear(green) + 0.0722 * Self.linear(blue)
        }

        func contrast(with other: RGB) -> Double {
            let mine = luminance, theirs = other.luminance
            return (max(mine, theirs) + 0.05) / (min(mine, theirs) + 0.05)
        }

        func mixed(toward other: RGB, by amount: Double) -> RGB {
            RGB(
                red: red + (other.red - red) * amount,
                green: green + (other.green - green) * amount,
                blue: blue + (other.blue - blue) * amount
            )
        }

        private static func linear(_ component: Double) -> Double {
            let value = min(max(component, 0), 1)
            return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
    }

    struct Palette: Equatable {
        var top: RGB
        var bottom: RGB
        var glyph: RGB
        /// The weakest glyph contrast anywhere on the tile.
        var minimumContrast: Double { min(top.contrast(with: glyph), bottom.contrast(with: glyph)) }
    }

    static func palette(for accent: RGB, increasedContrast: Bool = false) -> Palette {
        let target = increasedContrast ? 7.0 : 4.5
        guard accent.contrast(with: .white) >= 3.0 else {
            return Palette(top: accent.mixed(toward: .white, by: 0.28), bottom: accent, glyph: .black)
        }
        let base = deepened(accent, toReach: target)
        return Palette(top: base, bottom: base.mixed(toward: .black, by: 0.28), glyph: .white)
    }

    static func palette(for accent: Color, increasedContrast: Bool = false) -> Palette {
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        // `liveAccent` is always built from a six-digit hex value, so it resolves
        // to concrete sRGB in either scheme. If that ever stops being true, fall
        // back to Modula Teal and run it through the same checked palette rather
        // than guessing a glyph colour.
        guard UIColor(accent).getRed(&red, green: &green, blue: &blue, alpha: &alpha) else {
            return palette(for: RGB(red: Double(0x36) / 255, green: Double(0x9C) / 255, blue: Double(0xAA) / 255), increasedContrast: increasedContrast)
        }
        let clamp = { (value: CGFloat) in min(max(Double(value), 0), 1) }
        return palette(
            for: RGB(red: clamp(red), green: clamp(green), blue: clamp(blue)),
            increasedContrast: increasedContrast
        )
    }

    /// The smallest mix toward black that reaches `target` against white, or the
    /// accent untouched when it is already there. Bisection keeps the meeting
    /// side, so the returned colour never lands a rounding step below target.
    private static func deepened(_ accent: RGB, toReach target: Double) -> RGB {
        guard accent.contrast(with: .white) < target else { return accent }
        var failing = 0.0, meeting = 1.0
        for _ in 0..<40 {
            let middle = (failing + meeting) / 2
            if accent.mixed(toward: .black, by: middle).contrast(with: .white) >= target {
                meeting = middle
            } else {
                failing = middle
            }
        }
        return accent.mixed(toward: .black, by: meeting)
    }
}
