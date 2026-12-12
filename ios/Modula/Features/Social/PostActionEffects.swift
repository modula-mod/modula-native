import SwiftUI

// Round 33: Home feed post actions polish. Liking a post sends a small burst of hearts out of the
// like button; counts roll instead of jumping; Like, Repost and Save icons bounce once when they turn on.
// All motion is off with Reduce Motion.

struct PostLikeBurst: View {
    let trigger: Int
    var tint: Color
    nonisolated static let count = 6
    nonisolated static let radius: CGFloat = 22

    /// Offset of particle `index` at progress `p` (0...1), starting straight up.
    nonisolated static func offset(index: Int, progress p: Double) -> CGSize {
        let angle = Double(index) / Double(count) * 2 * Double.pi - Double.pi / 2
        let r = Double(radius) * p
        return CGSize(width: cos(angle) * r, height: sin(angle) * r)
    }

    /// Fades in and out over the burst; zero at rest and at the end.
    nonisolated static func opacity(_ p: Double) -> Double { max(0, sin(Double.pi * p)) }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // Find 110: KeyframeAnimator ignores Reduce Motion by itself, and
        // the caller only checked the system switch. Gated here on the one
        // policy, so Extra motion reduction stops the burst too. The like
        // itself (fill, count, haptic) is the feedback either way.
        if ModulaMotionPolicy.current(systemReduceMotion: reduceMotion).allowsCelebration {
            burst
        }
    }

    private var burst: some View {
        KeyframeAnimator(initialValue: 0.0, trigger: trigger) { p in
            ZStack {
                ForEach(0..<Self.count, id: \.self) { index in
                    Image(systemName: "heart.fill")
                        .font(.system(size: index.isMultiple(of: 2) ? 9 : 7, weight: .bold))
                        .foregroundStyle(tint)
                        .scaleEffect(0.6 + 0.6 * p)
                        .offset(Self.offset(index: index, progress: p))
                        .opacity(Self.opacity(p))
                }
            }
        } keyframes: { _ in
            MoveKeyframe(0.0)
            CubicKeyframe(1.0, duration: 0.55)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

enum PostCountFormat {
    /// Round 33 speed: one POSIX locale for every count on every card (was built per call, three
    /// times per post per render), and small numbers skip `String(format:)` entirely.
    static let posix = Locale(identifier: "en_US_POSIX")

    static func string(_ value: Int) -> String {
        if value < 1_000 { return String(value) }
        if value >= 10_000 {
            return String(format: "%.1fK", locale: posix, Double(value) / 1_000).replacingOccurrences(of: ".0K", with: "K")
        }
        return String(format: "%.1fK", locale: posix, Double(value) / 1_000)
    }
}
