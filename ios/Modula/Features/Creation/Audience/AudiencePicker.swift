import SwiftUI

struct AudiencePicker: View {
    @Binding var selection: AudienceSelection
    /// Composer context: no border at normal contrast (Andrei,
    /// 2026-12-15). Default keeps other surfaces (Settings catalog)
    /// exactly as they were.
    var borderless = false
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
            .frame(minHeight: 36)
            .contentShape(Capsule())
            .modulaGlass(
                in: Capsule(),
                interactive: true,
                // Composer pills (borderless): plain Liquid Glass, no accent wash —
                // the 22% accent tint read as a muddy pink/beige edge in Light Mode
                // (Andrei, 2026-12-21). Other surfaces keep their tint.
                tint: borderless ? nil : app.appearance.liveAccent.opacity(0.22),
                specular: !borderless,
                neverClear: borderless,
                borderless: borderless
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

/// Find 402: the second visible pill. Audience and reply permission
/// sit together above the writing canvas, before typing, because they
/// answer different questions: who can see it, and who can answer it.
/// Same glass capsule and menu shape as `AudiencePicker`, original to
/// Modula. No verified-only row, no region row (see
/// `ReplyPermissionSelection` for why region is gated).
struct ReplyPermissionPicker: View {
    @Binding var selection: ReplyPermissionSelection
    var borderless = false
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        Menu {
            ForEach(ReplyPermissionSelection.allCases, id: \.self) { option in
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
                Image(systemName: symbol)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                Text("Replies: \(selection.title)")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, ModulaSpacing.sm)
            .padding(.vertical, ModulaSpacing.xs)
            .frame(minHeight: 36)
            .contentShape(Capsule())
            .modulaGlass(
                in: Capsule(),
                interactive: true,
                // Composer pills (borderless): plain Liquid Glass, no accent wash —
                // the 22% accent tint read as a muddy pink/beige edge in Light Mode
                // (Andrei, 2026-12-21). Other surfaces keep their tint.
                tint: borderless ? nil : app.appearance.liveAccent.opacity(0.22),
                specular: !borderless,
                neverClear: borderless,
                borderless: borderless
            )
        }
        .accessibilityLabel("Who can reply")
        .accessibilityValue(selection.title)
        .accessibilityHint(selection.explanation)
        .accessibilityIdentifier("compose.replyPermission")
        .fontDesign(.default)
    }

    private var symbol: String {
        switch selection {
        case .everyone: "bubble.left.and.bubble.right"
        case .followers: "person.2"
        case .mentioned: "at"
        case .nobody: "slash.circle"
        }
    }
}
