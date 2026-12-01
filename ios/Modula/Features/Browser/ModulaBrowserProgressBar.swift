import SwiftUI

/// Round 17: the in-app browser's loading bar. A thin bar with a glowing "comet" head and a
/// shimmer running along it while the page loads; it fills to the end and fades out when the
/// load finishes, instead of vanishing part-way. With Reduce Motion it's a plain bar.
struct ModulaBrowserProgressBar: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var progress: Double
    var isLoading: Bool
    var tint: Color = .primary

    var body: some View {
        let shown = ModulaBrowserProgressBar.displayFraction(progress: progress, isLoading: isLoading)
        let visible = ModulaBrowserProgressBar.isVisible(progress: progress, isLoading: isLoading)
        GeometryReader { proxy in
            let width = proxy.size.width * shown
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(LinearGradient(colors: [tint.opacity(0.35), tint], startPoint: .leading, endPoint: .trailing))
                    .frame(width: width, height: 2.5)
                if !reduceMotion {
                    TimelineView(.animation(minimumInterval: 1 / 30, paused: !visible)) { context in
                        let phase = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.2) / 1.2
                        Capsule()
                            .fill(LinearGradient(colors: [.clear, .white.opacity(0.7), .clear], startPoint: .leading, endPoint: .trailing))
                            .frame(width: 60, height: 2.5)
                            .offset(x: (width + 60) * phase - 60)
                            .frame(width: width, alignment: .leading)
                            .clipped()
                            .blendMode(.plusLighter)
                    }
                    // The comet head: a soft glow at the leading edge.
                    Circle()
                        .fill(tint)
                        .frame(width: 8, height: 8)
                        .blur(radius: 4)
                        .offset(x: max(0, width - 6))
                        .opacity(width > 8 ? 0.9 : 0)
                }
            }
            .frame(height: 2.5)
        }
        .frame(height: 2.5)
        .opacity(visible ? 1 : 0)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: shown)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.35).delay(visible ? 0 : 0.15), value: visible)
        .accessibilityHidden(true)
    }

    /// While loading, never show less than a sliver (so a fresh load shows movement at once);
    /// once loading ends the bar completes to the full width before fading.
    static func displayFraction(progress: Double, isLoading: Bool) -> CGFloat {
        guard isLoading else { return 1 }
        return CGFloat(min(1, max(0.06, progress)))
    }

    static func isVisible(progress: Double, isLoading: Bool) -> Bool {
        isLoading && progress < 1
    }
}
