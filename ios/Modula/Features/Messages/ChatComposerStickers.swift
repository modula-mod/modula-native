import SwiftUI

/// One picked local sticker waiting in the chat composer. Identity is a fresh
/// UUID per pick: two picks of the same sticker are two strip items, not one.
struct PendingChatSticker: Identifiable, Hashable {
    let id = UUID()
    let sticker: ModulaSticker
}

/// Pending-sticker strip for chat (rich-content Phase 0, comments model):
/// picked stickers stay out of the draft text and their tokens are assembled
/// only at send time, so the composer never shows raw sticker tokens.
enum ChatPendingStickers {
    static let maxStickers = 4

    /// Tokens first, then the typed text, same formula as comments send.
    static func combinedText(typed: String, stickers: [PendingChatSticker]) -> String {
        let tokens = stickers.compactMap { ModulaLocalSticker.from($0.sticker)?.token }
        let typed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        return tokens.joined(separator: " ") + (tokens.isEmpty || typed.isEmpty ? "" : "\n") + typed
    }

    /// Whether the strip holds anything the send payload would carry
    /// (audit I13). Derived from combinedText itself, not the strip
    /// count, so the Send gate and the payload can never disagree: a
    /// pending item with no local token contributes nothing to either.
    static func hasSendableStickers(_ stickers: [PendingChatSticker]) -> Bool {
        !combinedText(typed: "", stickers: stickers).isEmpty
    }

    /// Pulls tokens back out of a stored draft: the strip owns them again and
    /// the field shows only the typed text. Runs on every draft load, so a
    /// failed send, an edit, or a conversation switch never surfaces raw tokens.
    static func extractDraft(_ stored: String) -> (stickers: [PendingChatSticker], text: String) {
        let (local, clean) = ModulaLocalSticker.extract(stored)
        return (local.map { PendingChatSticker(sticker: $0.asSticker) }, clean)
    }

    /// The stored draft after the strip changed: the typed words already
    /// in the store are kept, and only the tokens are
    /// replaced. This is what lets a host flush a pick or a removal the
    /// moment it happens, including a sticker with no words beside it,
    /// without owning a copy of the field.
    static func storedDraft(keepingTextFrom stored: String, stickers: [PendingChatSticker]) -> String {
        combinedText(typed: extractDraft(stored).text, stickers: stickers)
    }

    /// A recent-token chip (or any plain string) that is exactly one sticker
    /// token becomes a strip item; anything else stays draft text.
    static func stickerToken(_ piece: String) -> ModulaLocalSticker? {
        let (stickers, rest) = ModulaLocalSticker.extract(piece)
        guard stickers.count == 1, rest.isEmpty else { return nil }
        return stickers[0]
    }
}

/// Horizontal strip of pending sticker artwork above the chat field.
/// Tap a sticker to remove it before sending.
struct MessagePendingStickersStrip: View {
    let stickers: [PendingChatSticker]
    var onRemove: (PendingChatSticker) -> Void

    var body: some View {
        if !stickers.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(stickers) { pending in
                        ZStack(alignment: .topTrailing) {
                            Group {
                                if let local = ModulaLocalSticker.from(pending.sticker) {
                                    ModulaLocalStickerView(sticker: local, size: 44)
                                } else {
                                    Text(pending.sticker.emoji)
                                        .font(.system(size: 32))
                                }
                            }
                            .accessibilityLabel("\(pending.sticker.label) sticker")
                            Button {
                                onRemove(pending)
                                HapticEngine.shared.play(.selection)
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .background(Circle().fill(Color(uiColor: .systemBackground)))
                            }
                            .buttonStyle(.plain)
                            .offset(x: 6, y: -6)
                            .accessibilityLabel("Remove \(pending.sticker.label) sticker")
                        }
                        .padding(6)
                        .modulaGlass(in: RoundedRectangle(cornerRadius: 14, style: .continuous), interactive: false)
                        .accessibilityIdentifier("messages.composer.pendingSticker.\(pending.id.uuidString)")
                    }
                }
                .padding(.horizontal, ModulaLayout.contentInset)
            }
            .padding(.top, 6)
            .accessibilityIdentifier("messages.composer.pendingStickers")
        }
    }
}
