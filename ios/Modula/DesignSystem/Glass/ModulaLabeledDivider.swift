import SwiftUI

/// Round 42: THE labelled divider — a small glass capsule (symbol + label) between two rules that
/// fade out to the edges. Used by chats ("New messages") and the Home feed ("Since your last visit").
/// The label wraps rather than truncating at large text sizes.
struct ModulaLabeledDivider: View {
    /// `.standard`: primary caption, stronger rules ("New messages"). `.quiet`: small secondary label (chat day stamps).
    enum Style: Sendable { case standard, quiet }

    let title: String
    var symbol: String? = nil
    var detail: String? = nil
    var style: Style = .standard
    var accessibilityText: String? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    private var ruleOpacity: Double { style == .quiet ? 0.22 : 0.5 }

    var body: some View {
        HStack(spacing: 8) {
            ModulaDividerRule(leading: true, opacity: ruleOpacity)
                .frame(maxWidth: .infinity)
            HStack(spacing: 5) {
                if let symbol {
                    Image(systemName: symbol)
                        .symbolEffect(.bounce, options: .nonRepeating, value: shown)
                }
                Text(title)
                if let detail {
                    Text(verbatim: "·").foregroundStyle(.secondary)
                    Text(detail).foregroundStyle(.secondary)
                }
            }
            .font(style == .quiet ? .caption2.weight(.semibold) : .caption.weight(.semibold))
            .foregroundStyle(style == .quiet ? Color.secondary : Color.primary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, style == .quiet ? 10 : 12)
            .padding(.vertical, style == .quiet ? 4 : 5)
            .modulaGlass(in: Capsule(), interactive: false)
            .layoutPriority(1)
            ModulaDividerRule(leading: false, opacity: ruleOpacity)
                .frame(maxWidth: .infinity)
        }
        .onAppear { if !ModulaEffectGate.reduceMotion(reduceMotion) { shown = true } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText ?? [title, detail].compactMap { $0 }.joined(separator: ", "))
    }
}

/// A hairline that fades to clear towards the outer edge.
struct ModulaDividerRule: View {
    var leading: Bool
    var opacity: Double = 0.22

    var body: some View {
        LinearGradient(
            colors: leading ? [Color.primary.opacity(0), Color.primary.opacity(opacity)] : [Color.primary.opacity(opacity), Color.primary.opacity(0)],
            startPoint: .leading, endPoint: .trailing
        )
        .frame(height: 1)
        .accessibilityHidden(true)
    }
}
