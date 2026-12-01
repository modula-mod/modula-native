import SwiftUI

struct AudiencePicker: View {
    @Binding var selection: AudienceSelection
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        Menu {
            ForEach(AudienceSelection.allCases, id: \.self) { option in
                Button {
                    selection = option
                } label: {
                    VStack(alignment: .leading) {
                        Text(option.title)
                        Text(option.explanation)
                    }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: audienceSymbol)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                Text(selection.title)
                    .font(.subheadline.weight(.semibold))
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, ModulaSpacing.sm)
            .padding(.vertical, ModulaSpacing.xs)
            .modulaGlass(
                in: Capsule(),
                interactive: true,
                tint: app.appearance.liveAccent.opacity(0.22),
                specular: true
            )
        }
        .accessibilityLabel("Audience")
        .accessibilityValue(selection.title)
        .accessibilityHint(selection.explanation)
        .accessibilityIdentifier("compose.audience")
        .fontDesign(.default)
    }

    private var audienceSymbol: String {
        switch selection {
        case .everyone: "globe"
        case .followers: "person.2.fill"
        case .onlyMe: "lock.fill"
        }
    }
}
