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

/// The panel header: back chevron + real glass-capsule field + clear + save.
/// The field is the panel's reason, so it is present from the first frame —
/// the pushed screen's invisible-until-tapped `.searchable` field is the oddity
/// this fixes. Kept out of SearchScreen (already 746 lines) deliberately.
struct SearchOverlayHeader: View {
    @Binding var query: String
    var focused: FocusState<Bool>.Binding
    var isSaved: Bool
    var onBack: () -> Void
    var onToggleSave: () -> Void
    var onSubmit: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var hasQuery: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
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
                TextField("Search people, posts, modules, Moliboos", text: $query)
                    .focused(focused)
                    .submitLabel(.search)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onSubmit { onSubmit() }
                    .accessibilityLabel("Search Modula")
                    .accessibilityIdentifier("spatial.search.field")
                if hasQuery {
                    Button {
                        query = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 17))
                            .foregroundStyle(.secondary)
                            .frame(width: 28, height: 28)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                    .accessibilityIdentifier("spatial.search.clear")
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 44)
            .modulaGlass(in: Capsule(), interactive: true)
            .overlay {
                // Modula Teal focus ring (the app accent, Teal by default).
                Capsule().stroke(Color.accentColor, lineWidth: 1.5)
                    .opacity(focused.wrappedValue ? 1 : 0)
            }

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
