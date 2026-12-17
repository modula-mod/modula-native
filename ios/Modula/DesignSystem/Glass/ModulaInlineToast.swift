import SwiftUI

// Round 31: the one inline toast. Six screens each drew their own glass capsule toast (browser,
// Moliboo World, Moliboo Marketplace, Mascot Studio, GUBIC player, chat tools). They now share this
// component. Since 2026-12-16 it is a bridge, not a drawing: every one of those
// confirmations emerges from the Dynamic Island through `ModulaToastCenter`.

struct ModulaInlineToast: View {
    let text: String
    var symbol: String? = nil
    var font: Font = .footnote.weight(.semibold)
    var tint: Color? = nil
    var foreground: Color? = nil
    var minHeight: CGFloat = 38
    var announces = true

    var body: some View {
        // Draws nothing (2026-12-16): browser, Moliboo World and
        // Marketplace, Mascot Studio, the GUBIC and web-game players and
        // chat tools all confirm through the one island now, with their
        // own words unchanged -- including the honest not-recorded copy
        // a game achievement carries. The toast window is passthrough,
        // so a game surface keeps every touch outside the island item.
        // The styling fields stay so call sites did not have to change;
        // the island owns the look.
        Color.clear
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
            .onAppear { present() }
            .onChange(of: text) { _, _ in present() }
    }

    private func present() {
        ModulaToastCenter.shared.show(
            text, symbol: symbol ?? "info.circle",
            tone: symbol.map(ModulaToastTone.infer) ?? .info)
    }
}
