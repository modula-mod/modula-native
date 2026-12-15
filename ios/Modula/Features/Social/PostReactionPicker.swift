import SwiftUI

/// Any-emoji reactions: the picked emoji glyph is remembered on this device, while
/// the semantic reaction it maps to is sent to the server
/// (`ReactionBackendCapabilities.multiReactionHTTP == true`, PUT
/// `/v1/posts/:id/reaction`), so the reaction itself is visible to everyone.
@MainActor
@Observable
final class LocalEmojiReactionStore {
    static let shared = LocalEmojiReactionStore()
    private let key = "reactions.localEmoji"
    private(set) var byPost: [String: String]

    private init() { byPost = UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:] }

    func emoji(for postID: String) -> String? { byPost[postID] }

    func set(_ emoji: String?, for postID: String) {
        byPost[postID] = emoji
        UserDefaults.standard.set(byPost, forKey: key)
    }
}

/// Floating reaction picker anchored near Like on standard post cards and the action rail.
/// Round 62: a thin wrapper over the shared ModulaReactionPicker (same emoji, same look as
/// the Home feed card, comments, Reels and chat); it maps emoji to the server's reactions.
struct PostReactionPicker: View {
    let current: SocialReaction?
    var multiEnabled: Bool
    var postID: String? = nil
    var onSelect: (SocialReaction?) -> Void
    var onCancel: () -> Void

    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showsEmojiPanel = false
    @State private var burst: String?
    @State private var burstTrigger = 0

    private var options: [PostEmojiReaction] {
        multiEnabled ? PostEmojiReaction.quick : [PostEmojiReaction.heart]
    }

    /// Only a picker bound to a real post is an engagement write; the
    /// unbound catalogue fixture picks nothing anyone can see.
    private var isPaused: Bool { postID != nil && app.actingActor.isActingAsNonPrimary }

    private var selectedEmoji: String? {
        guard current != nil else { return nil }
        return postID.flatMap { PostEmojiReactionStore.shared.emoji(for: $0) } ?? current?.emoji ?? PostEmojiReaction.heart.emoji
    }

    var body: some View {
        ModulaReactionPicker(
            options: options.map { ModulaEmojiReactionOption(id: $0.emoji, emoji: $0.emoji, title: $0.title) },
            selectedID: selectedEmoji,
            onPick: { pick($0.emoji) },
            onMore: postID == nil || !multiEnabled ? nil : { showsEmojiPanel = true },
            paused: isPaused
        )
        .overlay { PickerReactionBurst(glyph: burst, trigger: burstTrigger).allowsHitTesting(false) }
        .sheet(isPresented: $showsEmojiPanel) {
            Group {
                // Shared-sheet step 5.
                ModulaSheet(sizing: .form) {
                    ModulaEmojiGrid { emoji in
                        showsEmojiPanel = false
                        pick(emoji)
                    }
                    .padding(.top, ModulaSpacing.sm)
                }
            }
            .modulaSheetStyle()
        }
        .accessibilityAction(.escape) { onCancel() }
        .accessibilityIdentifier("post.reaction.picker")
    }

    private func pick(_ emoji: String) {
        let removing = selectedEmoji == emoji
        let option = PostEmojiReaction.custom(emoji)
        if let postID {
            // Paused while acting: no persistent emoji and no burst,
            // just the explanation. Closing first so the alert is not
            // asked to present over this picker.
            guard PostEmojiReactionStore.shared.commit(
                removing || emoji == PostEmojiReaction.heart.emoji ? nil : emoji,
                for: postID,
                isPaused: isPaused
            ) else {
                onCancel()
                app.actingActor.noteEngagementPaused(.reaction)
                return
            }
        }
        fire(glyph: removing ? nil : emoji) { onSelect(removing ? nil : option.reaction) }
    }

    /// Plays the burst, then commits (immediately when Reduce Motion is on).
    private func fire(glyph: String?, then commit: @escaping () -> Void) {
        guard !reduceMotion, let glyph else { commit(); return }
        burst = glyph
        burstTrigger += 1
        // Speed: commit (optimistic update + network) almost immediately; the burst keeps playing.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: commit)
    }
}

/// Radial burst of the chosen reaction: a centre pop, a soft shock ring and 10 pieces on
/// varied radii/rotations. One animated value drives everything (cheap; no per-piece state).
private struct PickerReactionBurst: View {
    let glyph: String?
    let trigger: Int
    @State private var progress: CGFloat = 1

    var body: some View {
        ZStack {
            if let glyph, progress < 1 {
                Circle()
                    .stroke(Color.accentColor.opacity(0.5 * Double(1 - progress)), lineWidth: 3 * (1 - progress) + 0.5)
                    .frame(width: 30 + 110 * progress, height: 30 + 110 * progress)
                piece(glyph)
                    .scaleEffect(progress < 0.35 ? 0.6 + progress * 3 : 1.65 - (progress - 0.35) * 0.9)
                    .opacity(Double(progress < 0.6 ? 1 : (1 - progress) / 0.4))
                ForEach(0..<10, id: \.self) { i in
                    let angle = Double(i) / 10 * 2 * .pi + (i.isMultiple(of: 2) ? 0.15 : -0.1)
                    let reach: CGFloat = i % 3 == 0 ? 70 : (i % 3 == 1 ? 54 : 42)
                    piece(glyph)
                        .scaleEffect((0.45 + progress * 0.45) * (i % 3 == 0 ? 0.8 : 1))
                        .rotationEffect(.degrees(Double(i % 2 == 0 ? 1 : -1) * 40 * Double(progress)))
                        .offset(x: cos(angle) * reach * progress, y: sin(angle) * reach * 0.8 * progress - 10 * progress)
                        .opacity(Double(1 - progress))
                }
            }
        }
        .onChange(of: trigger) { _, _ in
            progress = 0
            withAnimation(.spring(response: 0.55, dampingFraction: 0.9)) { progress = 0.999 }
        }
    }

    @ViewBuilder private func piece(_ glyph: String) -> some View {
        if glyph.hasPrefix("sf:") {
            Image(systemName: String(glyph.dropFirst(3))).symbolVariant(.fill).foregroundStyle(Color.accentColor).font(.system(size: 16, weight: .bold))
        } else {
            Text(glyph).font(.system(size: 20))
        }
    }
}
