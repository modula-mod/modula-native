import SwiftUI

// Round 30: in-app browser toolbar polish.
// - The reload button carries a thin load-progress ring while a page loads.
// - Dragging the address pill sideways now follows your finger (rubber-banded) and shows a back /
//   forward chevron once the swipe will navigate.
// - Speed: page-load progress only republishes in 2% steps (WebKit reports many tiny deltas,
//   each of which re-rendered the whole browser).

enum ModulaBrowserSwipe {
    /// Distance at which a release navigates (matches the existing 70 pt threshold).
    static let threshold: CGFloat = 70

    /// Rubber-banded pill offset for a horizontal drag (never more than ~28 pt).
    static func rubber(_ translation: CGFloat) -> CGFloat {
        let limit: CGFloat = 28
        let sign: CGFloat = translation < 0 ? -1 : 1
        let x = abs(translation)
        return sign * limit * (1 - 1 / (x / limit * 0.55 + 1))
    }

    /// Chevron fades in over the second half of the swipe and is solid past the threshold.
    static func hintOpacity(_ translation: CGFloat) -> Double {
        let x = abs(translation)
        return Double(min(max((x - threshold / 2) / (threshold / 2), 0), 1))
    }
}

enum ModulaBrowserProgressStep {
    /// Publish only on a 2% change, the first tick, or completion.
    static func shouldPublish(old: Double, new: Double) -> Bool {
        if new >= 1 || new <= 0 { return new != old }
        return abs(new - old) >= 0.02
    }
}

/// Thin progress ring around the round reload button.
struct ModulaBrowserReloadRing: View {
    let progress: Double
    let isLoading: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Circle()
            .trim(from: 0, to: isLoading ? max(0.04, min(progress, 1)) : 0)
            .stroke(Color.primary.opacity(0.75), style: StrokeStyle(lineWidth: 2, lineCap: .round))
            .rotationEffect(.degrees(-90))
            .padding(2)
            .opacity(isLoading ? 1 : 0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: progress)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.3), value: isLoading)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Back / forward chevron that appears beside the address pill during a swipe.
struct ModulaBrowserSwipeHint: View {
    let translation: CGFloat

    var body: some View {
        Image(systemName: translation > 0 ? "chevron.backward.circle.fill" : "chevron.forward.circle.fill")
            .font(.title3)
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(.primary)
            .opacity(ModulaBrowserSwipe.hintOpacity(translation))
            .scaleEffect(0.8 + 0.2 * ModulaBrowserSwipe.hintOpacity(translation))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}
