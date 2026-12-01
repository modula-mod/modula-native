import SwiftUI

// Round 31: the one inline toast. Six screens each drew their own glass capsule toast (browser,
// Moliboo World, Moliboo Marketplace, Mascot Studio, GUBIC player, chat tools). They now share this
// component: same type, padding and glass, optional symbol, wraps instead of truncating, and
// announces itself to VoiceOver. Global toasts still go through `ModulaToastCenter` / `ModulaToastHost`.

struct ModulaInlineToast: View {
    let text: String
    var symbol: String? = nil
    var font: Font = .footnote.weight(.semibold)
    var tint: Color? = nil
    var foreground: Color? = nil
    var minHeight: CGFloat = 38
    var announces = true

    var body: some View {
        HStack(spacing: 7) {
            if let symbol {
                Image(systemName: symbol)
                    .symbolRenderingMode(.hierarchical)
                    .accessibilityHidden(true)
            }
            Text(text)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(font)
        .foregroundStyle(foreground ?? Color.primary)
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .frame(minHeight: minHeight)
        .modulaGlass(in: Capsule(), interactive: false, tint: tint)
        .shadow(color: .black.opacity(0.08), radius: 10, y: 4)
        .padding(.horizontal, 24)
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isStaticText)
        .onAppear {
            if announces { UIAccessibility.post(notification: .announcement, argument: text) }
        }
    }
}
