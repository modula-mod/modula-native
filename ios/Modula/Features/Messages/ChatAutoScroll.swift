import SwiftUI

// Finds 490/491: reader-controlled chat auto-scrolling, and custom
// VoiceOver rotors built only from the messages already loaded.

/// Find 491: which message IDs are genuinely new at the tail, and
/// whether the reader has paused following.
///
/// The count behind the "3 new — Latest" pill is a set of IDs, never a
/// counter that increments per render: a batch of three counts three,
/// each ID counts once however often the thread re-renders, an edit
/// (same ID, new words) counts nothing, a deletion counts nothing,
/// and older history paged in at the top counts nothing because it
/// lands before the last known ID. It is not an unread count and no
/// server read state is inferred from it -- read marking keeps its
/// own existing rules.
struct ChatAutoScrollTracker: Equatable {
    /// Explicit Pause. Scrolling away also stops following (the view
    /// checks the reader's place), but only Latest or sending clears
    /// an explicit pause.
    private(set) var isPaused = false
    private var knownIDs: Set<MessageID>?
    private(set) var newIDs: [MessageID] = []

    var newCount: Int { newIDs.count }

    /// Registers the loaded IDs in thread order and returns the IDs
    /// that are genuinely new at the tail. The first load is a
    /// baseline, not news; a wholesale replacement (no known ID left,
    /// e.g. an account reset) re-baselines rather than calling the
    /// whole thread new.
    mutating func observe(ids: [MessageID]) -> [MessageID] {
        guard let known = knownIDs else {
            knownIDs = Set(ids)
            return []
        }
        guard let lastKnown = ids.lastIndex(where: { known.contains($0) }) else {
            knownIDs = Set(ids)
            newIDs = []
            return []
        }
        var seen = known
        var fresh: [MessageID] = []
        for id in ids[(lastKnown + 1)...] where seen.insert(id).inserted {
            fresh.append(id)
        }
        knownIDs = known.union(ids)
        // A new message deleted again before the reader returns is no
        // longer there to jump to.
        let present = Set(ids)
        newIDs.removeAll { !present.contains($0) }
        return fresh
    }

    mutating func noteNew(_ ids: [MessageID]) {
        for id in ids where !newIDs.contains(id) { newIDs.append(id) }
    }

    mutating func pause() { isPaused = true }

    /// Latest, or sending: following resumes and the pill count goes.
    mutating func resume() {
        isPaused = false
        newIDs = []
    }

    /// The reader is back at the end under their own steam; an
    /// explicit pause still holds until Latest or sending.
    mutating func reachedBottom() {
        if !isPaused { newIDs = [] }
    }
}

/// Find 490: the rotor categories a loaded thread can honestly offer.
/// Loaded records only -- older messages that have not been paged in
/// are not promised, and a deleted message leaves every rotor.
enum ChatRotors {
    static func media(_ items: [Message]) -> [Message] {
        items.filter { !$0.isDeleted && !$0.attachments.isEmpty }
    }

    static func mentions(_ items: [Message]) -> [Message] {
        items.filter { !$0.isDeleted && !$0.mentions.isEmpty }
    }

    static func label(_ message: Message) -> String {
        let who = message.isOwn ? "You" : message.sender.displayName
        let words = message.previewText.trimmingCharacters(in: .whitespacesAndNewlines)
        return words.isEmpty ? who : "\(who): \(words)"
    }
}

/// Attaches the Media and Mentions rotors only when the loaded thread
/// actually holds some, so VoiceOver never offers an empty rotor.
/// Each entry scrolls its exact message into the lazy stack first.
struct ChatRotorModifier: ViewModifier {
    let items: [Message]
    let namespace: Namespace.ID
    let proxy: ScrollViewProxy

    func body(content: Content) -> some View {
        let media = ChatRotors.media(items)
        let mentions = ChatRotors.mentions(items)
        return content
            .modifier(OneRotor(title: "Media", entries: media, namespace: namespace, proxy: proxy))
            .modifier(OneRotor(title: "Mentions", entries: mentions, namespace: namespace, proxy: proxy))
    }

    private struct OneRotor: ViewModifier {
        let title: String
        let entries: [Message]
        let namespace: Namespace.ID
        let proxy: ScrollViewProxy

        @ViewBuilder
        func body(content: Content) -> some View {
            if entries.isEmpty {
                content
            } else {
                content.accessibilityRotor(Text(verbatim: title)) {
                    ForEach(entries) { message in
                        AccessibilityRotorEntry(Text(verbatim: ChatRotors.label(message)), id: message.id, in: namespace) {
                            proxy.scrollTo(message.id, anchor: .center)
                        }
                    }
                }
            }
        }
    }
}
