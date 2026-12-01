import Foundation
import SwiftUI

/// Optical alignment and a short, asset-free animation for emoji-only (jumbo) messages.
///
/// Licence: there is no bundled third-party artwork. Glyphs are Apple Color Emoji (system
/// font). Motion is a SwiftUI keyframe (bounce, beat, wiggle, pop, shake, float) so playback
/// is instant, adds no bundle bytes, and needs no extra dependency. If we later drop in
/// animated WebP/APNG for a curated set, prefer [Noto Animated Emoji](https://github.com/googlefonts/noto-emoji-animation)
/// (Apache License 2.0) and load them lazily from `AnimatedEmoji/` via ImageIO.
enum MessageEmojiOptics {
    /// Apple Color Emoji sits a little low in a line box. A small lift centres it in pills,
    /// reaction bars and jumbo messages.
    static func baselineOffset(for fontSize: CGFloat) -> CGFloat {
        max(0.5, fontSize * 0.07)
    }
}

enum MessageAnimatedEmoji {
    enum Motion: String, Equatable, Sendable {
        case bounce, beat, wiggle, pop, shake, float
    }

    /// Curated top set (~30). Anything else still renders jumbo, but stays still.
    static let catalog: [String: Motion] = [
        "❤️": .beat, "🧡": .beat, "💛": .beat, "💚": .beat, "💙": .beat, "💜": .beat,
        "🖤": .beat, "🤍": .beat, "💖": .beat, "💔": .shake,
        "😂": .shake, "😅": .shake, "😍": .beat, "🥰": .beat, "😊": .bounce, "😘": .beat,
        "😭": .bounce, "😮": .pop, "😢": .bounce, "😡": .shake, "🤔": .wiggle, "😎": .float,
        "👍": .bounce, "👎": .bounce, "👏": .pop, "🙏": .float, "👋": .wiggle, "💪": .bounce, "🤝": .bounce,
        "🔥": .pop, "🎉": .pop, "🥳": .pop, "💯": .pop, "✨": .pop, "⭐": .pop, "🚀": .float,
        "🎂": .bounce, "🎁": .bounce, "👀": .wiggle,
    ]

    static func motion(for emoji: String) -> Motion? {
        if let exact = catalog[emoji] { return exact }
        // Skin-tone / ZWJ variants: match the first scalar against a catalog key.
        guard let first = emoji.unicodeScalars.first else { return nil }
        return catalog.first(where: { $0.key.unicodeScalars.first == first })?.value
    }

    /// Animate only when the cell is on screen, Reduce Motion is off, and the phone isn't in Low Power Mode.
    static func shouldAnimate(reduceMotion: Bool, lowPower: Bool, visible: Bool) -> Bool {
        visible && !reduceMotion && !lowPower
    }
}

/// One to three emoji, large and bubble-free. Plays its motion once when it appears, then
/// rests; tap to replay. Frozen under Reduce Motion and Low Power Mode.
struct MessageJumboEmojiView: View {
    let text: String
    let pointSize: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var plays = 0
    @State private var visible = false
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled

    var body: some View {
        let glyphs = Array(text.trimmingCharacters(in: .whitespacesAndNewlines).filter { !$0.isWhitespace })
        let frozen = !MessageAnimatedEmoji.shouldAnimate(reduceMotion: reduceMotion, lowPower: lowPower, visible: visible)
        HStack(spacing: max(2, pointSize * 0.08)) {
            ForEach(Array(glyphs.enumerated()), id: \.offset) { _, character in
                MessageAnimatedEmojiGlyph(
                    emoji: String(character),
                    pointSize: pointSize,
                    plays: frozen ? 0 : plays
                )
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text.trimmingCharacters(in: .whitespacesAndNewlines))
        .accessibilityIdentifier("messages.bubble.jumboEmoji")
        .accessibilityAddTraits(frozen ? [] : .isButton)
        .accessibilityHint(frozen ? "" : "Plays the animation again")
        .onTapGesture {
            guard MessageAnimatedEmoji.shouldAnimate(reduceMotion: reduceMotion, lowPower: lowPower, visible: true) else { return }
            plays += 1
        }
        .onAppear {
            visible = true
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            if MessageAnimatedEmoji.shouldAnimate(reduceMotion: reduceMotion, lowPower: lowPower, visible: true), plays == 0 {
                plays = 1
            }
        }
        .onDisappear { visible = false }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
    }
}

struct MessageAnimatedEmojiGlyph: View {
    let emoji: String
    let pointSize: CGFloat
    var plays: Int
    private var motion: MessageAnimatedEmoji.Motion? { MessageAnimatedEmoji.motion(for: emoji) }

    var body: some View {
        let label = Text(emoji)
            .font(.system(size: pointSize))
            .baselineOffset(MessageEmojiOptics.baselineOffset(for: pointSize))
            .frame(minWidth: pointSize, minHeight: pointSize, alignment: .center)
            .fixedSize()
        if plays == 0 || motion == nil {
            label
        } else {
            // One 0…1 progress track (cheap, easy on the type checker). Pose is sampled in code.
            label.keyframeAnimator(initialValue: 0.0, trigger: plays) { view, progress in
                let pose = Self.pose(progress, motion: motion ?? .bounce)
                view
                    .scaleEffect(x: pose.sx, y: pose.sy)
                    .rotationEffect(.degrees(pose.rotation))
                    .offset(x: pose.x, y: pose.y)
            } keyframes: { _ in
                KeyframeTrack(\.self) {
                    LinearKeyframe(0.0, duration: 0.01)
                    LinearKeyframe(1.0, duration: 0.48)
                }
            }
        }
    }

    struct Pose {
        var sx: CGFloat = 1
        var sy: CGFloat = 1
        var rotation: Double = 0
        var x: CGFloat = 0
        var y: CGFloat = 0
    }

    /// Piecewise pose for `progress` in 0…1. Pure, so unit tests can snapshot it.
    static func pose(_ progress: CGFloat, motion: MessageAnimatedEmoji.Motion) -> Pose {
        let t = min(1, max(0, progress))
        switch motion {
        case .bounce:
            let up = t < 0.35 ? (t / 0.35) : 1 - ((t - 0.35) / 0.65)
            return Pose(sx: 1 + 0.18 * up, sy: 1 - 0.08 * up + 0.12 * max(0, 0.5 - t), y: -8 * bounce(t))
        case .beat:
            let beat = t < 0.45 ? pulse(t / 0.45) : (t < 0.8 ? 0.7 * pulse((t - 0.45) / 0.35) : 0)
            return Pose(sx: 1 + 0.26 * beat, sy: 1 + 0.26 * beat)
        case .wiggle:
            return Pose(rotation: Double(12 * sin(t * .pi * 3) * (1 - t)), x: 2 * CGFloat(sin(t * .pi * 3)) * (1 - t))
        case .pop:
            let pop = t < 0.3 ? (t / 0.3) : (1 - ((t - 0.3) / 0.7))
            return Pose(sx: 1 + 0.28 * pop, sy: 1 + 0.28 * pop)
        case .shake:
            let decay = 1 - t
            return Pose(rotation: Double(8 * sin(t * .pi * 6) * decay), x: 3 * CGFloat(sin(t * .pi * 6)) * decay)
        case .float:
            return Pose(y: -10 * bounce(t))
        }
    }

    private static func pulse(_ t: CGFloat) -> CGFloat { t < 0.5 ? (t * 2) : (2 - t * 2) }
    private static func bounce(_ t: CGFloat) -> CGFloat { sin(t * .pi) }
}

/// Centred emoji used in reaction pills, the focus bar, and quick-reply chips.
struct MessageEmojiLabel: View {
    let emoji: String
    var fontSize: CGFloat = 17

    var body: some View {
        Text(emoji)
            .font(.system(size: fontSize))
            .baselineOffset(MessageEmojiOptics.baselineOffset(for: fontSize))
            .frame(minWidth: fontSize + 4, minHeight: fontSize + 4, alignment: .center)
    }
}
