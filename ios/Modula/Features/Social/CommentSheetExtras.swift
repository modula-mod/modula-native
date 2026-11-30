import SwiftUI

// Round 38: comments sheet polish.
// - "Parent" on a reply now flashes the parent comment softly after the jump, so you see where you landed.
// - Very long comments fold to eight lines with "Read more" / "Show less" (nothing is ever cut off for good).
// - Speed: each row formats its timestamp and checks for spoilers once. ViewThatFits builds both of its
//   layouts, so the relative time was formatted twice per row per render, and the spoiler scan ran twice.

enum CommentFold {
    static let collapsedLines = 8
    static func isLong(_ text: String) -> Bool {
        text.count > 420 || text.split(separator: "\n", omittingEmptySubsequences: false).count > collapsedLines
    }
}

/// Soft accent wash that fades in and out on the comment you jumped to.
struct CommentFlashHighlight: View {
    let active: Bool
    var tint: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        RoundedRectangle(cornerRadius: 14, style: .continuous)
            .fill(tint.opacity(active ? 0.14 : 0))
            .padding(.horizontal, -8)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: active)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

enum CommentFlashTiming {
    static let holdSeconds: Double = 1.3
}
