import SwiftUI

/// The Modula wordmark: the supplied vector asset (`ModulaWordmark`, dark ink in Light, light ink in Dark).
/// Never typeset the brand name in its place. `onDark` forces the light-ink variant over dark artwork.
struct ModulaWordmark: View {
    var height: CGFloat = 22
    var onDark = false
    static let aspect: CGFloat = 2968.6 / 830

    var body: some View {
        Image("ModulaWordmark")
            .renderingMode(.original)
            .resizable()
            .scaledToFit()
            .frame(width: height * Self.aspect, height: height)
            .environment(\.colorScheme, onDark ? .dark : colorSchemeFallback)
            .accessibilityLabel("Modula")
            .accessibilityIdentifier("modula.wordmark")
    }

    @Environment(\.colorScheme) private var colorSchemeFallback
}

/// The brand in the shell's own headers: Home's top bar and the
/// sidebar. One component so the two can never drift apart again --
/// same traced asset, same height, same Dynamic Type scaling and
/// cap, following the wordmark setting in both places. The asset
/// frame is the whole geometry, so alignment is the header's, with
/// no per-screen padding baked in here.
struct ModulaShellWordmark: View {
    var brand: AppearanceStore.BrandWordmark
    @ScaledMetric(relativeTo: .title) private var scaledHeight: CGFloat = ModulaLayout.shellWordmarkHeight

    private var height: CGFloat {
        min(scaledHeight, ModulaLayout.shellWordmarkMaximumHeight)
    }

    var body: some View {
        switch brand {
        case .modula: ModulaWordmark(height: height)
        case .moliboos: MoliboosWordmark(height: height)
        }
    }
}
