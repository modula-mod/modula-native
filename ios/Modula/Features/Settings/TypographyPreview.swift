import SwiftUI

enum FontSampleKind: String, CaseIterable, Identifiable, Hashable {
    case letters
    case numbers
    case body
    case symbols

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .letters: "textformat"
        case .numbers: "number"
        case .body: "text.alignleft"
        case .symbols: "asterisk"
        }
    }

    var label: String {
        switch self {
        case .letters: "Letters"
        case .numbers: "Numbers"
        case .body: "Body"
        case .symbols: "Symbols"
        }
    }

    var accessibilityLabel: String { label }
}

struct TypographyPreviewCard: View {
    var family: AppearanceStore.FontFamily
    @State private var sample: FontSampleKind = .letters
    @Environment(AppEnvironment.self) private var app
    @ScaledMetric(relativeTo: .largeTitle) private var heroSize: CGFloat = 42

    var body: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            VStack(alignment: .leading, spacing: 10) {
                Text(sampleTitle)
                    .font(.system(size: heroSize * app.appearance.textSize.scale, weight: .bold, design: design))
                    .foregroundStyle(.primary)
                    .minimumScaleFactor(0.6)
                    .lineLimit(2)
                    .accessibilityIdentifier("typography.sample.hero")
                Text(sampleBody)
                    .font(.system(.body, design: design))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Text("\(AppearanceSettingsView.fontLabel(family)) · \(app.appearance.textSize.rawValue.capitalized) text · follows Dynamic Type")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)

            // Standard segmented control (replaces the retired ContainedLoopPicker / EdgeLoop reel).
            ModulaSegmentedControl("Sample", selection: $sample, options: FontSampleKind.allCases) { $0.label }
            .accessibilityIdentifier("typography.sample.picker")
        }
        // Grow with the sample instead of clipping the last line at larger text sizes.
        .frame(minHeight: 176)
        .fixedSize(horizontal: false, vertical: true)
        .padding(ModulaSpacing.md)
        .modulaMaterial(.content, in: RoundedRectangle(cornerRadius: app.appearance.interfaceShape.radius(for: .contentCard), style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("typography.preview")
    }

    private var design: Font.Design {
        switch family {
        case .rounded, .geometric: .rounded
        case .editorial: .serif
        case .mono: .monospaced
        default: .default
        }
    }

    private var sampleTitle: String {
        switch sample {
        case .letters: "Aa"
        case .numbers: "0123456789"
        case .body: "Headline"
        case .symbols: "* & ¶ @"
        }
    }

    private var sampleBody: String {
        switch sample {
        case .letters:
            "The quick brown fox jumps over the lazy dog."
        case .numbers:
            "0123456789  24.6K  1,280"
        case .body:
            "Your digital world, your way. Clear type, deliberate rhythm, comfortable reading."
        case .symbols:
            "#modula  @identity  —  ★  ✓  →"
        }
    }
}
