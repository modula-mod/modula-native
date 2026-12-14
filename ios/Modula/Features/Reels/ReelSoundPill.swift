import SwiftUI

// Round 37: Reels overlay.
// - The music line is now a glass sound pill: a live equalizer (the Board's shared BoardEqualizer)
//   while the reel plays, a music note when paused, and the scrolling title.
// - Hashtags under the caption are glass chips, with "+N" when there are more than four.
// - Speed: the marquee only scrolls for the active, playing reel. Neighbouring pages that SwiftUI keeps
//   alive (and paused reels) used to tick a 30 fps TimelineView each.

enum ReelSoundPillText {
    /// Nil when the server sent no audio: the pill and the rail disc are
    /// then not drawn at all. A synthesised "Original audio · <creator>"
    /// claimed an attribution nobody had made.
    static func title(audio: ReelAudio?) -> String? {
        guard let audio else { return nil }
        return audio.artist.map { "\($0) · \(audio.title)" } ?? audio.title
    }

    /// Shown chips and the "+N" overflow count.
    static func chips(_ tags: [String], limit: Int = 4) -> (shown: [String], more: Int) {
        (Array(tags.prefix(limit)), max(0, tags.count - limit))
    }
}

struct ReelSoundPill: View {
    let title: String
    var isPlaying: Bool
    var reduceMotion: Bool

    var body: some View {
        HStack(spacing: 7) {
            Group {
                if isPlaying && !reduceMotion {
                    BoardEqualizer(animated: true)
                        .frame(width: 16, height: 14)
                        .transition(.opacity)
                } else {
                    Image(systemName: "music.note")
                        .font(.caption.weight(.bold))
                        .frame(width: 16, height: 14)
                        .transition(.opacity)
                }
            }
            .accessibilityHidden(true)
            ReelMarqueeText(text: title, reduceMotion: reduceMotion, active: isPlaying)
                .frame(width: 168, alignment: .leading)
        }
        .foregroundStyle(.white.opacity(0.92))
        .padding(.horizontal, 10)
        .frame(height: 30)
        .modulaGlass(in: Capsule(), interactive: false, tint: .black.opacity(0.2))
        .environment(\.colorScheme, .dark)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: isPlaying)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Sound: \(title)")
        .accessibilityIdentifier("reels.sound")
    }
}

/// A hashtag chip over video.
struct ReelTagChip: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.white.opacity(0.95))
            .fixedSize()
            .padding(.horizontal, 9)
            .frame(height: 28)
            .modulaGlass(in: Capsule(), interactive: false, tint: .black.opacity(0.18))
            .environment(\.colorScheme, .dark)
            // A 28pt chip inside a 44pt target.
            .frame(minHeight: 44)
            .contentShape(Rectangle())
    }
}
