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

// MARK: - Peel to reveal (find 445)

/// Pure peel maths, unit-tested. A peel is a way in, never a gate: the
/// tap control beside it does exactly the same thing, so the gesture
/// only has to feel right, not carry the feature.
enum ModulaPeelRevealMath {
    /// How far the corner must travel for a finished drag to count.
    static let threshold: CGFloat = 36
    /// The corner fold drawn at rest, so the card says it can be peeled
    /// before anyone touches it.
    static let restingFold: CGFloat = 22
    /// The fold never grows past this, however far the finger goes: the
    /// cover is a card, not a sheet of paper to tear off.
    static let maximumFold: CGFloat = 72

    /// Fold size for a drag in progress. Dragging up and towards the
    /// leading side peels; anything else leaves the resting fold.
    static func fold(translation: CGSize) -> CGFloat {
        let travel = max(0, -translation.width) + max(0, -translation.height)
        return min(maximumFold, restingFold + travel * 0.5)
    }

    /// The state a finished corner drag asks for, or nil to leave it.
    /// Peeling inwards reveals a hidden card; pushing the corner back
    /// hides a revealed one. A short drag changes nothing.
    static func revealed(afterDrag translation: CGSize, currently: Bool) -> Bool? {
        let inwards = max(0, -translation.width) + max(0, -translation.height)
        let outwards = max(0, translation.width) + max(0, translation.height)
        if inwards >= threshold, !currently { return true }
        if outwards >= threshold, currently { return false }
        return nil
    }
}

/// Find 445: a card whose corner peels to what is beneath, for content
/// its author chose to hide (a spoiler), never for anything essential
/// and never as the only way in. The audit found inline spoilers in
/// comments, with a named VoiceOver control, and post spoilers with no
/// reveal at all; no peel existed anywhere.
///
/// The hidden content is not in the view tree while the card is closed
/// and untouched, so VoiceOver, search and a screenshot of the closed
/// card cannot read it. It appears under the cover only while a finger
/// is actually peeling, and for good once revealed. Reveal and Hide are
/// one always-visible button of equal size; the drag lives on the corner
/// alone, never the whole card, so it does not fight the feed's scroll.
/// Reduce Motion swaps the cover for the content with a fade and draws
/// no fold travelling; Reduce Transparency keeps the cover opaque
/// (it always is -- a translucent spoiler cover would be a leak).
struct ModulaPeelRevealCard<Content: View>: View {
    var title: String
    var revealLabel = "Reveal"
    var hideLabel = "Hide"
    /// Where the revealed choice lives, when the caller owns it --
    /// a post card hoists it above its swipe, whose liquid-metal
    /// conditional remounts this card twice per finger. Nil keeps
    /// it here, as before. The peel drag itself is always local:
    /// it cannot be standing when anything else takes the finger.
    var revealed: Binding<Bool>? = nil
    @ViewBuilder var content: () -> Content

    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(AppEnvironment.self) private var app: AppEnvironment?
    @ModulaLivePalette private var palette
    @Environment(\.layoutDirection) private var layoutDirection
    @State private var localIsRevealed = false
    private var isRevealed: Bool {
        get { revealed?.wrappedValue ?? localIsRevealed }
        nonmutating set {
            if let revealed { revealed.wrappedValue = newValue }
            else { localIsRevealed = newValue }
        }
    }
    @State private var drag: CGSize?

    private var reduced: Bool { ModulaEffectGate.reduceMotion(systemReduceMotion) }
    private var fold: CGFloat {
        reduced ? ModulaPeelRevealMath.restingFold
            : ModulaPeelRevealMath.fold(translation: drag ?? .zero)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
            HStack(spacing: ModulaSpacing.xs) {
                Image(systemName: isRevealed ? "eye" : "eye.slash")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Button(isRevealed ? hideLabel : revealLabel) { setRevealed(!isRevealed) }
                    .font(.caption.weight(.semibold))
                    .frame(minWidth: 72, minHeight: ModulaLayout.minimumTouch)
                    .contentShape(Rectangle())
                    .accessibilityLabel(isRevealed ? "\(hideLabel) \(title.lowercased())"
                                                   : "\(revealLabel) \(title.lowercased())")
            }
            if isRevealed {
                content()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .overlay(alignment: .bottomTrailing) { cornerHandle }
                    .transition(.opacity)
            } else {
                cover
            }
        }
        .padding(.horizontal, ModulaSpacing.sm)
        .padding(.vertical, ModulaSpacing.xs)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(palette.elevated, in: RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous)
            .strokeBorder(palette.separator, lineWidth: 0.5))
        .animation(reduced ? .easeOut(duration: 0.12)
                   : ModulaMotion.animation(isRevealed ? .reveal : .dismiss,
                                            personality: app?.appearance.motion ?? .standard,
                                            reduceMotion: systemReduceMotion),
                   value: isRevealed)
    }

    /// The opaque cover, with the fold at its bottom trailing corner.
    /// While a peel is in progress the content shows in the triangle the
    /// fold has lifted, which is the whole point of peeling rather than
    /// tapping; at rest nothing of it is drawn.
    private var cover: some View {
        ZStack(alignment: .bottomTrailing) {
            if drag != nil, !reduced {
                content()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityHidden(true)
            }
            palette.surface
                .clipShape(ModulaPeelCoverShape(fold: fold))
                .overlay {
                    ModulaPeelFoldShape(fold: fold)
                        .fill(palette.elevated)
                        .overlay(ModulaPeelFoldShape(fold: fold).stroke(palette.separator, lineWidth: 0.5))
                }
                .scaleEffect(x: layoutDirection == .rightToLeft ? -1 : 1, y: 1)
                .accessibilityHidden(true)
            cornerHandle
        }
        // Fixed, so the closed card never says how much is hidden and a
        // peel in progress cannot resize the row under the finger.
        .frame(height: 56)
        .clipShape(RoundedRectangle(cornerRadius: ModulaRadius.small, style: .continuous))
    }

    /// A full touch target at the corner, and the only place the drag
    /// lives. Hidden from VoiceOver on purpose: the named Reveal and
    /// Hide button above is the equal, discoverable control, and a
    /// second unlabelled stop would only confuse the order.
    private var cornerHandle: some View {
        Color.clear
            .frame(width: ModulaLayout.minimumTouch, height: ModulaLayout.minimumTouch)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 8)
                    .onChanged { drag = normalised($0.translation) }
                    .onEnded { value in
                        drag = nil
                        if let next = ModulaPeelRevealMath.revealed(afterDrag: normalised(value.translation),
                                                                    currently: isRevealed) {
                            setRevealed(next)
                        }
                    }
            )
            .accessibilityHidden(true)
    }

    private func setRevealed(_ revealed: Bool) {
        guard revealed != isRevealed else { return }
        ModulaFeedback.play(revealed ? .open : .close)
        isRevealed = revealed
    }

    /// The maths thinks of the corner as bottom trailing in a
    /// left-to-right layout; a drag is physical, so mirror it first.
    private func normalised(_ translation: CGSize) -> CGSize {
        layoutDirection == .rightToLeft
            ? CGSize(width: -translation.width, height: translation.height)
            : translation
    }
}

/// The cover with its bottom trailing corner cut away by the fold.
private struct ModulaPeelCoverShape: Shape {
    var fold: CGFloat
    var animatableData: CGFloat {
        get { fold }
        set { fold = newValue }
    }
    func path(in rect: CGRect) -> Path {
        let f = min(fold, min(rect.width, rect.height))
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - f))
        path.addLine(to: CGPoint(x: rect.maxX - f, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

/// The lifted corner itself: the triangle folded back over the cover,
/// with a soft curve on its free edge rather than a hard diagonal.
private struct ModulaPeelFoldShape: Shape {
    var fold: CGFloat
    var animatableData: CGFloat {
        get { fold }
        set { fold = newValue }
    }
    func path(in rect: CGRect) -> Path {
        let f = min(fold, min(rect.width, rect.height))
        let top = CGPoint(x: rect.maxX, y: rect.maxY - f)
        let leading = CGPoint(x: rect.maxX - f, y: rect.maxY)
        let tip = CGPoint(x: rect.maxX - f, y: rect.maxY - f)
        var path = Path()
        path.move(to: top)
        path.addQuadCurve(to: tip, control: CGPoint(x: rect.maxX - f * 0.25, y: rect.maxY - f))
        path.addQuadCurve(to: leading, control: CGPoint(x: rect.maxX - f, y: rect.maxY - f * 0.25))
        path.closeSubpath()
        return path
    }
}
