import SwiftUI

/// Empty state with a symbol or illustration and optional primary / secondary actions.
/// Use this whenever a screen can tell the person what to do next (the shared
/// `ModulaEmptyState` has no action slot).
struct ModulaEmptyScene: View {
    var title: String
    var message: String
    var symbol: String
    var illustration: SproutIllustration? = nil
    var primaryTitle: String? = nil
    var primaryAction: (() -> Void)? = nil
    var secondaryTitle: String? = nil
    var secondaryAction: (() -> Void)? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hops = 0

    var body: some View {
        VStack(spacing: ModulaSpacing.md) {
            art
            Text(title)
                .font(.title3.weight(.semibold))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            if primaryTitle != nil || secondaryTitle != nil {
                VStack(spacing: ModulaSpacing.xs) {
                    if let primaryTitle, let primaryAction {
                        Button(primaryTitle, action: {
                            HapticEngine.shared.play(.lightImpact)
                            primaryAction()
                        })
                        .buttonStyle(.modulaPrimary)
                        .frame(maxWidth: 280)
                    }
                    if let secondaryTitle, let secondaryAction {
                        Button(secondaryTitle, action: {
                            HapticEngine.shared.play(.selection)
                            secondaryAction()
                        })
                        .font(.body.weight(.semibold))
                        .frame(maxWidth: 280, minHeight: 44)
                        .buttonStyle(.plain)
                    }
                }
                .padding(.top, ModulaSpacing.xs)
            }
        }
        .padding(ModulaSpacing.lg)
        .frame(maxWidth: 440)
        .background {
            let card = RoundedRectangle(cornerRadius: 30, style: .continuous)
            Color.clear.modulaGlass(in: card, interactive: false, specular: true)
        }
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
        .accessibilityValue(message)
        .modulaPageEntrance()
    }

    @ViewBuilder
    private var art: some View {
        if let illustration {
            SproutIllustrationView(illustration: illustration, height: 168)
                .accessibilityHidden(true)
        } else {
            MolibooEmptyArt(mood: MolibooEmptyMood.mood(for: symbol), size: 50)
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: symbol)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.primary)
                        .frame(width: 30, height: 30)
                        .modulaGlass(in: Circle(), interactive: false)
                        .offset(x: -6, y: -4)
                }
                .scaleEffect(hops == 0 ? 1 : 1.04)
                .animation(ModulaEffectGate.reduceMotion(reduceMotion) ? nil : .spring(response: 0.28, dampingFraction: 0.55), value: hops)
                .contentShape(Rectangle())
                .onTapGesture {
                    if !ModulaEffectGate.reduceMotion(reduceMotion) { hops += 1 }
                    HapticEngine.shared.play(.lightImpact)
                }
                .accessibilityHidden(true)
        }
    }
}
