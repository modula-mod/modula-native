import SwiftUI

/// What the search panel gives the Search screen: how to close, and how to open
/// a destination (close first, then push on the origin stack — the dock's
/// close-then-open pattern). Absent in the pushed screen, which navigates directly.
/// Passed as a plain init parameter (the layer constructs the screen directly),
/// not an environment key — the closures capture the layer, so the value is
/// deliberately not Sendable.
struct SearchOverlayContext {
    var close: () -> Void
    var openDestination: (AppRoute) -> Void
}

/// Sets an accessibility identifier only when `id` is non-nil (overlay-only
/// test hooks, without touching the pushed screen's identifiers).
private struct OverlayAccessibilityIdentifierModifier: ViewModifier {
    var id: String?
    func body(content: Content) -> some View {
        if let id { content.accessibilityIdentifier(id) } else { content }
    }
}

extension View {
    func overlayAccessibilityIdentifier(_ id: String?) -> some View {
        modifier(OverlayAccessibilityIdentifierModifier(id: id))
    }
}

/// The panel header: back chevron + one plain field + clear + save.
/// The field is the panel's reason, so it is present from the first frame —
/// the pushed screen's invisible-until-tapped `.searchable` field is the oddity
/// this fixes. Kept out of SearchScreen (already 746 lines) deliberately.
struct SearchOverlayHeader: View {
    @Binding var query: String
    /// The panel's own open state. FullBodyPanel keeps its content mounted
    /// while it travels out (and never unmounts at all if Search reopens
    /// inside that window), so unmount is far too late to stop a microphone.
    var isPanelOpen: Bool
    var focused: FocusState<Bool>.Binding
    var isSaved: Bool
    var onBack: () -> Void
    var onToggleSave: () -> Void
    var onSubmit: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Real on-device dictation, the same engine Moliboo uses. Partial
    /// transcripts land in the field as they are heard, so the panel's own
    /// debounced search shows real results for the words so far.
    @StateObject private var dictation = NodusDictation()
    /// The search field's editor controller: the field is the shared
    /// editor in plain, single-line mode, so Search gets the modula
    /// keyboard like chats and the composer — one keyboard
    /// personality everywhere, not the stock keyboard here alone.
    @State private var editorController = ModulaRichEditorController()

    private var hasQuery: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            fieldRow
            if let status = dictation.status {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(status)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("spatial.search.voice.status")
                    if dictation.isListening {
                        Button("Cancel") { dictation.cancel() }
                            .font(.caption.weight(.semibold))
                            .buttonStyle(.plain)
                            .accessibilityLabel("Cancel voice search")
                            .accessibilityHint("Discards what was heard and restores the search field")
                            .accessibilityIdentifier("spatial.search.voice.cancel")
                    }
                }
                .padding(.leading, 54)
            }
        }
        // Closing Search stops the microphone the moment the panel state
        // closes — Back, dismiss drag, escape or opening a destination —
        // not 700 ms later at unmount, and reopening inside that window
        // finds no old session still listening. A hard stop, not a finish:
        // nothing may write into the field after the panel has gone.
        .onChange(of: isPanelOpen) { _, open in
            if !open { dictation.stop() }
        }
        .onDisappear { dictation.stop() }
        // A denied permission or an unavailable language must reach a
        // VoiceOver user, not just sit under the field.
        .onChange(of: dictation.status) { _, status in
            if let status { AccessibilityNotification.Announcement(status).post() }
        }
    }

    private var fieldRow: some View {
        HStack(spacing: 10) {
            Button(action: onBack) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            // Deliberately "Back", not "Close": it is the back control, and its
            // behaviour is now honest — it goes back to where you were.
            .accessibilityLabel("Back")
            .accessibilityHint("Closes Search")
            .accessibilityIdentifier("spatial.search.back")

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                ZStack(alignment: .leading) {
                    if query.isEmpty {
                        Text("Search people, posts, modules, Moliboos")
                            .font(.body)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                    ModulaRichTextEditor(
                        text: $query,
                        // The editor takes a plain Binding<Bool>; the
                        // panel's FocusState binding is bridged across.
                        isFocused: Binding(
                            get: { focused.wrappedValue },
                            set: { focused.wrappedValue = $0 }),
                        controller: editorController,
                        spellCheck: false,
                        autocapitalize: false,
                        returnSends: true,
                        richText: false,
                        maxLines: 1,
                        onReturn: { onSubmit() },
                        // Queries teach the keyboard nothing, and this
                        // field has no emoji panel of its own: a nil
                        // identity still allows the keyboard, and no
                        // emoji panel means no emoji key — never a
                        // lesser grid of its own (the #947 rule).
                        keyboardIdentity: nil,
                        keyboardEligible: true)
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel("Search modula")
                    .accessibilityIdentifier("spatial.search.field")
                }
                ModulaVoiceInputControl(
                    dictation: dictation,
                    idleLabel: "Search by voice",
                    listeningStatus: "Listening on this iPhone — audio is not uploaded. Only the words in the search field are sent to modula to find results.",
                    identifier: "spatial.search.voice",
                    current: { query },
                    apply: { query = $0 }
                )
                if hasQuery, !dictation.isListening {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 17))
                            .foregroundStyle(.secondary)
                            .frame(width: 32, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                    .accessibilityIdentifier("spatial.search.clear")
                }
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 44)
            // The field is the panel's one control surface: a glass capsule
            // floating on the frosting, no accent ring shouting over the
            // list. Liquid Glass on iOS 26, material before it and opaque
            // under Reduce Transparency (modulaGlass decides).
            .modulaGlass(in: Capsule(), interactive: false)

            if hasQuery {
                Button(action: onToggleSave) {
                    Image(systemName: isSaved ? "bookmark.fill" : "bookmark")
                        .contentTransition(ModulaEffectGate.reduceMotion(reduceMotion) ? ContentTransition.identity : ContentTransition.symbolEffect(.replace))
                        .symbolEffect(.bounce, value: ModulaEffectGate.reduceMotion(reduceMotion) ? false : isSaved)
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .tint(.primary)
                .accessibilityLabel(isSaved ? "Remove saved search" : "Save search")
                .accessibilityIdentifier("search.save")
            }
        }
    }
}
