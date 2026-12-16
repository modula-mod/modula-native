import SwiftUI

// Round 24: Reels gestures. Double-tap the left or right edge of a video to jump back / forward
// 5 seconds (a glass ripple with chevrons shows where), and a big time bubble while scrubbing.
// The centre double-tap still likes the reel.

enum ReelSeekSide: Equatable, Sendable {
    case back, forward

    var seconds: Double { self == .back ? -ReelSeekZone.step : ReelSeekZone.step }
    var symbol: String { self == .back ? "backward.fill" : "forward.fill" }
    var label: String { self == .back ? "Back \(Int(ReelSeekZone.step)) seconds" : "Forward \(Int(ReelSeekZone.step)) seconds" }
}

enum ReelSeekZone {
    static let step: Double = 5
    /// Share of the width on each side that seeks instead of liking.
    static let edgeFraction: CGFloat = 0.28

    static func side(for x: CGFloat, width: CGFloat) -> ReelSeekSide? {
        guard width > 0 else { return nil }
        if x < width * edgeFraction { return .back }
        if x > width * (1 - edgeFraction) { return .forward }
        return nil
    }
}

enum ReelTime {
    /// 5 -> "0:05", 75 -> "1:15", 3725 -> "1:02:05". Negative / non-finite -> "0:00".
    static func format(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0:00" }
        let total = Int(seconds.rounded(.down))
        let h = total / 3600, m = (total % 3600) / 60, s = total % 60
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}

/// Edge ripple for a double-tap seek: a soft glass half-moon on the tapped side with the
/// direction glyph and "5s". Re-fires on every `trigger` change; a quick fade under Reduce Motion.
struct ReelSeekRipple: View {
    var side: ReelSeekSide
    var trigger: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var visible = false
    @State private var hideTask: Task<Void, Never>?

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width * 0.42
            ZStack {
                if visible {
                    Ellipse()
                        .fill(.white.opacity(0.14))
                        .frame(width: w * 2, height: geo.size.height * 1.1)
                        .offset(x: side == .back ? -w : w)
                        .transition(.opacity)
                    VStack(spacing: 6) {
                        Image(systemName: side.symbol)
                            .font(.title2.weight(.bold))
                            .symbolEffect(.bounce, options: .nonRepeating, value: ModulaEffectGate.reduceMotion(reduceMotion) ? 0 : trigger)
                        Text("\(Int(ReelSeekZone.step))s")
                            .font(.footnote.weight(.bold).monospacedDigit())
                    }
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.35), radius: 4, y: 1)
                    .offset(x: side == .back ? -geo.size.width * 0.3 : geo.size.width * 0.3)
                    .transition(ModulaEffectGate.reduceMotion(reduceMotion) ? AnyTransition.opacity : AnyTransition.scale(scale: 0.6).combined(with: .opacity))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: trigger) { _, _ in
            withAnimation(ModulaEffectGate.reduceMotion(reduceMotion) ? nil : .snappy(duration: 0.18)) { visible = true }
            hideTask?.cancel()
            hideTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(650))
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.25)) { visible = false }
            }
        }
    }
}

/// Big "0:12 / 0:45" glass bubble in the middle of the reel while the progress bar is being scrubbed.
struct ReelScrubTimeBubble: View {
    let controller: ModulaVideoPlaybackController

    var body: some View {
        ZStack {
            if controller.isScrubbing, controller.duration > 0 {
                HStack(spacing: 6) {
                    Text(ReelTime.format(controller.progress * controller.duration))
                        .foregroundStyle(.white)
                        .contentTransition(.numericText())
                    Text(verbatim: "/").foregroundStyle(.white.opacity(0.6))
                    Text(ReelTime.format(controller.duration)).foregroundStyle(.white.opacity(0.75))
                }
                .font(.title2.weight(.bold).monospacedDigit())
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .modulaGlass(in: Capsule(), tint: .black.opacity(0.3))
                .transition(.opacity.combined(with: .scale(scale: 0.9)))
            }
        }
        .animation(.snappy(duration: 0.2), value: controller.isScrubbing)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
    }
}
