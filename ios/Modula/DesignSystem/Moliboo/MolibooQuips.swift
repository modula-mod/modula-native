import SwiftUI

// Round 25: Moliboo 2D interactions in empty states. Poke it a few times and it talks back in a
// small glass speech bubble; stroke (drag across) it and little hearts float up. Flat 2D only.

enum MolibooQuips {
    static let lines = [
        "Hi! 👋",
        "That tickles!",
        "Nothing here yet — want to start something?",
        "I'm keeping this spot warm.",
        "Boop!",
        "Okay, okay, I'm awake!",
    ]

    /// No bubble for the first two pokes, then one line per poke, cycling.
    static func line(forPoke pokes: Int) -> String? {
        guard pokes >= 3 else { return nil }
        return lines[(pokes - 3) % lines.count]
    }
}

struct MolibooSpeechBubble: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.footnote.weight(.semibold))
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: 220)
            .modulaGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous), interactive: false)
            .overlay(alignment: .bottom) {
                Image(systemName: "arrowtriangle.down.fill")
                    .font(.system(size: 10))
                    .foregroundStyle(.thinMaterial)
                    .offset(y: 7)
            }
            .accessibilityLabel("Moliboo says: \(text)")
    }
}

/// Three hearts that float up and fade from the Moliboo each time `trigger` changes.
struct MolibooPetHearts: View {
    var trigger: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            ForEach(0..<3, id: \.self) { i in
                Image(systemName: "heart.fill")
                    .font(.system(size: CGFloat(10 + i * 3)))
                    .foregroundStyle(.pink.opacity(0.85))
                    .keyframeAnimator(initialValue: HeartFrame(), trigger: trigger) { content, f in
                        content.offset(x: CGFloat(i - 1) * 16, y: f.y).opacity(f.opacity).scaleEffect(f.scale)
                    } keyframes: { _ in
                        KeyframeTrack(\.y) { LinearKeyframe(0, duration: 0.01); CubicKeyframe(-46 - Double(i) * 10, duration: 0.9) }
                        KeyframeTrack(\.opacity) { LinearKeyframe(1, duration: 0.05); LinearKeyframe(1, duration: 0.45); LinearKeyframe(0, duration: 0.4) }
                        KeyframeTrack(\.scale) { SpringKeyframe(1.0, duration: 0.3, spring: .bouncy); LinearKeyframe(0.8, duration: 0.6) }
                    }
            }
        }
        .opacity(trigger == 0 || ModulaEffectGate.reduceMotion(reduceMotion) ? 0 : 1)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    struct HeartFrame {
        var y: Double = 0
        var opacity: Double = 0
        var scale: Double = 0.4
    }
}
