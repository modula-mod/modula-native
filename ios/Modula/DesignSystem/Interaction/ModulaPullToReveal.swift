import SwiftUI

/// Pure pull-to-reveal maths, unit-tested like `HapticGate`.
enum ModulaPullRevealMath {
    /// How far the grabber must travel before a drag counts as a pull rather
    /// than a stray touch.
    static let threshold: CGFloat = 24

    /// The state a finished grabber drag asks for, or nil to leave it as it is:
    /// pulling down reveals, pushing up hides, anything shorter changes nothing.
    static func revealed(afterDrag translation: CGFloat, currently: Bool) -> Bool? {
        if translation >= threshold { return currently ? nil : true }
        if translation <= -threshold { return currently ? false : nil }
        return nil
    }
}

/// A card with a second, real layer in place (X-UI foundation, 11 Dec 2026):
/// version and permissions, what is new, a receipt and its status, metadata,
/// context — without losing place. Only ever real data, never a placeholder
/// layer, and the caller owns the binding so the revealed state persists
/// wherever the caller persists it.
///
/// The drag lives on the visible grabber row only, never the whole card: a
/// card-wide vertical drag inside a ScrollView fights scrolling and swipe-back
/// (the X-UI gesture-discipline warning). The grabber is also a Button — tap
/// toggles — so nothing essential is gesture-only. Detail expands in place
/// (height and opacity; opacity only when motion is reduced, through
/// `ModulaEffectGate` so Extra motion reduction counts — the state change
/// carries no animation, so the card's height lands still, and only the
/// detail's own opacity transition animates). One material surface
/// for the whole card, no per-row blur, so it stays cheap in a long list on an
/// older device.
struct ModulaPullToReveal<Front: View, Detail: View>: View {
    @Binding var isRevealed: Bool
    var detailLabel: String
    @ViewBuilder var front: () -> Front
    @ViewBuilder var detail: () -> Detail

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppEnvironment.self) private var app: AppEnvironment?

    private var reduced: Bool { ModulaEffectGate.reduceMotion(reduceMotion) }

    var body: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            front()
            if isRevealed {
                detail()
                    .transition(reduced
                                ? .opacity.animation(ModulaMotion.animation(.reveal,
                                                                             personality: app?.appearance.motion ?? .standard,
                                                                             reduceMotion: reduceMotion))
                                : .opacity.combined(with: .offset(y: -6)))
            }
            grabber
        }
        .padding(ModulaSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modulaMaterial(.content,
                        in: RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous))
        // No state animation at all when reduced: ModulaMotion's shortened
        // ease-out would still animate the card's height. The fade lives on
        // the detail's transition alone, so opacity is all that moves.
        .animation(reduced ? nil
                   : ModulaMotion.animation(.reveal, personality: app?.appearance.motion ?? .standard,
                                            reduceMotion: reduceMotion),
                   value: isRevealed)
    }

    private var grabber: some View {
        Button {
            setRevealed(!isRevealed)
        } label: {
            HStack(spacing: ModulaSpacing.sm) {
                Text(detailLabel)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                ModulaSheetHandle(topPadding: 0, bottomPadding: 0)
                Spacer()
                Image(systemName: isRevealed ? "chevron.up" : "chevron.down")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: ModulaLayout.minimumTouch)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(detailLabel)
        .accessibilityValue(isRevealed ? "Shown" : "Hidden")
        .accessibilityHint(isRevealed ? "Hides the detail" : "Shows the detail")
        .simultaneousGesture(
            DragGesture(minimumDistance: 12)
                .onEnded { value in
                    if let next = ModulaPullRevealMath.revealed(afterDrag: value.translation.height,
                                                                currently: isRevealed) {
                        setRevealed(next)
                    }
                }
        )
    }

    private func setRevealed(_ revealed: Bool) {
        guard revealed != isRevealed else { return }
        ModulaFeedback.play(revealed ? .open : .close)
        isRevealed = revealed
    }
}
