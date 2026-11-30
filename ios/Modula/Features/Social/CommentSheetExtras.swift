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

/// Round 50: when a comments sheet opens with an unsent draft from last time, say so above the
/// composer: "Draft restored", with Clear. It hides as soon as you edit or send. A leaf view, so
/// only this chip (not the whole sheet) re-reads the draft per keystroke.
struct CommentRestoredDraftChip: View {
    let store: PostCommentsStore
    let restored: String
    var onDone: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if store.draft == restored, !restored.isEmpty {
            HStack(spacing: 8) {
                Label("Draft restored", systemImage: "arrow.uturn.backward.circle")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                ModulaChip(title: "Clear", selected: false, symbol: "xmark", size: .small) {
                    withAnimation(reduceMotion ? nil : .snappy) { store.draft = "" }
                    HapticEngine.shared.play(.selection)
                    onDone()
                }
                .accessibilityLabel("Clear restored draft")
                .accessibilityIdentifier("comments.draft.clear")
            }
            .padding(.horizontal, ModulaSpacing.md)
            .transition(.opacity)
            .accessibilityElement(children: .contain)
        }
    }
}
