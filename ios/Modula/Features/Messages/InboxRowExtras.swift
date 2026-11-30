import SwiftUI

// Round 36: chat inbox rows.
// - Someone typing shows live in the row ("Ana is typing…" with a soft dot wave) instead of the last message.
// - Muted chats' unread badges go grey, so only chats you care about shout in accent.
// - Media messages (kind .media) read "📷 Photo or video" (with the caption after it) instead of a blank line.
// - Speed: the preview's link glyph classifies the URL once (it was classified up to twice per row redraw).

enum InboxRowPreview {
    enum Glyph: Equatable { case photo, video, link, none }

    /// One classification per preview string.
    static func glyph(for raw: String) -> Glyph {
        guard let url = MessageInlineContent.firstURL(in: raw) else { return .none }
        let bare = raw.trimmingCharacters(in: .whitespacesAndNewlines) == url.absoluteString
        switch MessageInlineContent.classify(url) {
        case .image where bare: return .photo
        case .video where bare: return .video
        default: return .link
        }
    }

    static func typingCaption(_ people: [ConversationParticipant], isGroup: Bool) -> String {
        guard isGroup else { return "typing…" }
        let names = people.map { $0.displayName.split(separator: " ").first.map(String.init) ?? $0.displayName }
        switch names.count {
        case 0: return "typing…"
        case 1: return "\(names[0]) is typing…"
        case 2: return "\(names[0]) and \(names[1]) are typing…"
        default: return "\(names[0]) and \(names.count - 1) others are typing…"
        }
    }

    /// Muted chats get a grey badge.
    static func badgeTint(muted: Bool, theme: Color?, accent: Color) -> Color {
        muted ? Color(uiColor: .systemGray2) : (theme ?? accent)
    }
}

/// Live "typing…" line for an inbox row.
struct InboxTypingPreview: View {
    let caption: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        HStack(spacing: 6) {
            PhaseAnimator(reduceMotion || scenePhase != .active ? [0] : [0, 1, 2]) { phase in
                HStack(spacing: 3) {
                    ForEach(0..<3, id: \.self) { index in
                        Circle()
                            .fill(Color.primary)
                            .frame(width: 5, height: 5)
                            .opacity(reduceMotion ? 0.7 : (phase == index ? 1 : 0.35))
                    }
                }
            } animation: { _ in .easeInOut(duration: 0.3) }
            Text(caption)
                .italic()
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .transition(.opacity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(caption)
        .accessibilityIdentifier("messages.row.typing")
    }
}
