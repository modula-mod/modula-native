import SwiftUI

/// Pure slide-to-confirm maths, unit-tested like `HapticGate`.
enum ModulaSlideConfirmMath {
    /// Release at or past this and the action commits; below it, nothing happens.
    static let threshold: CGFloat = 0.8
    static let detents: [CGFloat] = [0.25, 0.5, 0.75]

    static func clamped(_ progress: CGFloat) -> CGFloat { min(1, max(0, progress)) }

    /// How many detents a move crosses, in either direction, so dragging back
    /// feels the same steps it passed on the way out.
    static func detentsCrossed(from: CGFloat, to: CGFloat) -> Int {
        detents.filter { detent in
            (from < detent && to >= detent) || (from > detent && to <= detent)
        }.count
    }

    /// Judged on the progress at release only: dragging past the threshold and
    /// back again cancels.
    static func commits(progress: CGFloat) -> Bool { progress >= threshold }
}

/// Deliberate confirmation for consequential actions (X-UI foundation,
/// 11 Dec 2026): broad permission grants, publishing, destructive module
/// actions, handing control to or from a Moliboo, sensitive Finance
/// confirmations where real. Never routine taps, and never a substitute for
/// real authorisation on the server — this fronts an action that really
/// happens, it does not authorise it.
///
/// Commits on release past 0.8, not mid-drag, so dragging back cancels (the
/// App Lock track's flaw; App Lock itself is untouched). Haptic detents at
/// 0.25 / 0.5 / 0.75, a `complete` cue on commit, spring back otherwise, and
/// no sound ticks while dragging. A visible standard confirm button under the
/// track is built in, not optional, plus the track's own accessibility
/// action — VoiceOver, Switch Control and motor access never depend on the
/// drag. Once committed it stays committed (no double fire) until the caller
/// changes `resetToken`, for example after a failed request it wants retried.
struct ModulaSlideToConfirm: View {
    enum Role: Sendable { case standard, destructive }

    var title: String
    var confirmTitle: String
    var role: Role = .standard
    var isEnabled = true
    var resetToken: Int = 0
    var onConfirm: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.layoutDirection) private var layoutDirection
    @Environment(AppEnvironment.self) private var app: AppEnvironment?
    @State private var progress: CGFloat = 0
    @State private var dragStart: CGFloat?
    @State private var committed = false

    private static let trackHeight: CGFloat = 56
    private static let knob: CGFloat = 48
    private var active: Bool { isEnabled && !committed }
    private var tint: Color { role == .destructive ? .red : .modulaPrimaryFill }
    private var reduced: Bool { ModulaEffectGate.reduceMotion(reduceMotion) }

    var body: some View {
        VStack(spacing: ModulaSpacing.sm) {
            track
            confirmButton
        }
        .opacity(isEnabled ? 1 : 0.45)
        .onChange(of: resetToken) { _, _ in
            committed = false
            dragStart = nil
            withAnimation(reduced ? nil : motion) { progress = 0 }
        }
    }

    private var motion: Animation? {
        ModulaMotion.animation(.interactiveGesture, personality: app?.appearance.motion ?? .standard,
                               reduceMotion: reduceMotion)
    }

    private var track: some View {
        GeometryReader { geo in
            let travel = max(1, geo.size.width - Self.knob - 8)
            let sign: CGFloat = layoutDirection == .rightToLeft ? -1 : 1
            ZStack(alignment: .leading) {
                // Progress fill: a plain colour under the one glass surface,
                // never a second blur.
                Capsule()
                    .fill(tint.opacity(0.18))
                    .frame(width: Self.knob + 8 + travel * progress)
                Text(title)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity)
                    .opacity(1 - Double(progress))
                    .accessibilityHidden(true)
                knobView
                    .offset(x: sign * (4 + travel * progress))
                    .gesture(drag(travel: travel, sign: sign))
            }
            .frame(width: geo.size.width, height: Self.trackHeight)
        }
        .frame(height: Self.trackHeight)
        .modulaGlass(in: Capsule(), interactive: false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(committed ? "Confirmed" : "\(Int((progress * 100).rounded())) percent")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: confirmTitle) { if active { commit() } }
    }

    private var knobView: some View {
        Image(systemName: committed ? "checkmark" : "chevron.forward")
            .font(.body.weight(.bold))
            .foregroundStyle(role == .destructive ? Color.white : Color.modulaOnPrimary)
            .frame(width: Self.knob, height: Self.knob)
            .background(tint, in: Circle())
            .contentShape(Circle())
    }

    private func drag(travel: CGFloat, sign: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 1)
            .onChanged { value in
                guard active else { return }
                if dragStart == nil { dragStart = progress }
                let start = dragStart ?? 0
                let next = ModulaSlideConfirmMath.clamped(start + sign * value.translation.width / travel)
                if ModulaSlideConfirmMath.detentsCrossed(from: progress, to: next) > 0 {
                    HapticEngine.shared.play(.dragThreshold)
                }
                progress = next
            }
            .onEnded { _ in
                dragStart = nil
                guard active else { return }
                if ModulaSlideConfirmMath.commits(progress: progress) {
                    commit()
                } else {
                    withAnimation(reduced ? nil : motion) { progress = 0 }
                }
            }
    }

    @ViewBuilder
    private var confirmButton: some View {
        if role == .destructive {
            Button(confirmTitle, role: .destructive) { commit() }
                .buttonStyle(.bordered)
                .disabled(!active)
        } else {
            Button(confirmTitle) { commit() }
                .buttonStyle(ModulaPrimaryButtonStyle(haptic: nil))
                .disabled(!active)
        }
    }

    private func commit() {
        guard active else { return }
        committed = true
        withAnimation(reduced ? nil : motion) { progress = 1 }
        ModulaFeedback.play(.complete)
        onConfirm()
    }
}


// MARK: - Find 442: hold to confirm, never hold-only

/// Pure hold-to-confirm maths, unit-tested like `ModulaSlideConfirmMath`.
enum ModulaHoldConfirmMath {
    /// Long enough that a stray tap or brush never commits, short enough
    /// that a deliberate hold is not a chore.
    static let duration: TimeInterval = 1.2

    static func clamped(_ progress: CGFloat) -> CGFloat { min(1, max(0, progress)) }

    static func progress(elapsed: TimeInterval) -> CGFloat {
        clamped(CGFloat(elapsed / duration))
    }

    /// Judged on the sustained hold only: releasing early, however close,
    /// cancels — there is no "nearly".
    static func commits(elapsed: TimeInterval) -> Bool { elapsed >= duration }
}

/// Sustained-hold confirmation for a destructive action where friction
/// genuinely helps (find 442), distinct from the slide above: the finger
/// stays put and the fill shows exactly how far the hold has got, so
/// letting go is always a visible way out. Only for irreversible
/// destruction a stray tap could reach — never routine actions, never
/// stacked on a flow that already carries stronger friction (Delete
/// Account keeps its toggle, typed DELETE and password step-up, and
/// gains nothing from a hold), and never presented as security: it
/// fronts a real action, the server still authorises it.
///
/// An equal, visible, non-hold confirm button is built in, not optional,
/// plus the hold surface's own accessibility action — VoiceOver, Switch
/// Control and motor access confirm in one activation, never by holding.
/// Once committed it stays committed (no double fire) until the caller
/// changes `resetToken`, for example after a failed request.
struct ModulaHoldToConfirm: View {
    var title: String
    var confirmTitle: String
    var isEnabled = true
    var resetToken: Int = 0
    var onConfirm: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var progress: CGFloat = 0
    @State private var holding = false
    @State private var committed = false

    private var active: Bool { isEnabled && !committed }

    var body: some View {
        VStack(spacing: ModulaSpacing.sm) {
            holdSurface
            // The equal non-hold path: same action, same weight, one tap.
            Button(confirmTitle, role: .destructive) { commit() }
                .buttonStyle(.bordered)
                .frame(minHeight: ModulaLayout.minimumTouch)
                .disabled(!active)
                .accessibilityIdentifier("hold-confirm.button")
        }
        .opacity(isEnabled ? 1 : 0.45)
        .onChange(of: resetToken) { _, _ in
            committed = false
            holding = false
            progress = 0
        }
    }

    private var holdSurface: some View {
        ZStack {
            Capsule().fill(Color.red.opacity(0.14))
            // The fill is status, not decoration: a plain linear fill
            // under Reduce Motion too, never a spring or a pulse.
            Capsule()
                .fill(Color.red.opacity(0.38))
                .scaleEffect(x: max(progress, 0.0001), y: 1, anchor: .leading)
                .opacity(progress > 0 ? 1 : 0)
            Label(committed ? "Confirmed" : holding ? "Keep holding…" : title,
                  systemImage: committed ? "checkmark" : "hand.point.up.left.fill")
                .font(.body.weight(.semibold))
                .foregroundStyle(.red)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, minHeight: 56)
        .contentShape(Capsule())
        .onLongPressGesture(
            minimumDuration: ModulaHoldConfirmMath.duration,
            maximumDistance: 24,
            pressing: { pressing in
                guard active else { return }
                holding = pressing
                if pressing {
                    HapticEngine.shared.play(.selection)
                    withAnimation(.linear(duration: ModulaHoldConfirmMath.duration)) { progress = 1 }
                } else if !committed {
                    // Released early: the fill drains, nothing happened.
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { progress = 0 }
                }
            },
            perform: { commit() }
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(committed ? "Confirmed" : "Not confirmed")
        .accessibilityHint("Or use the \(confirmTitle) button below")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: confirmTitle) { if active { commit() } }
        // Default activation too, explicitly: a VoiceOver double-tap on
        // the surface itself confirms, not only the named action.
        .accessibilityAction { if active { commit() } }
        .accessibilityIdentifier("hold-confirm.surface")
    }

    private func commit() {
        guard active else { return }
        committed = true
        holding = false
        progress = 1
        ModulaFeedback.play(.complete)
        onConfirm()
    }
}
