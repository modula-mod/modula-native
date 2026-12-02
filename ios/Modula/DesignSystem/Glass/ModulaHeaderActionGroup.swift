import SwiftUI

// MARK: - Shared header action group
//
// One glass capsule for the top-right action group (call, video, options, …)
// everywhere a group control exists. Extracted from the chat detail header
// (ConversationView), which is the reference: 40 pt cells, `.body` semibold
// glyphs, 1×16 separators at `Color.primary.opacity(0.14)`, system toolbar
// glass on iOS 26 and a `modulaGlass` capsule below it.
//
// Call sites list their actions in order; dividers are inserted automatically
// between the actions that are actually present, so conditional actions
// (a circle toggle, a contact-matched star) never leave a stray divider.
// Items keep their own size when larger than one cell (the call phone+video
// pair is one composite item); anything smaller gets a 40×40 minimum hit
// target. Glyph styling comes from the group, so call sites only carry
// actions, accessibility labels/identifiers and genuine deviations
// (e.g. the Chats list `+` stays `.bold`).
// Pass `standalone: true` where no toolbar draws the capsule (custom overlay
// chrome such as the PDF reader top bar): the group then draws its own.

/// Collects the actions of a `ModulaHeaderActionGroup` into an array, erasing
/// each one so `if`/`else` branches and conditional items compose.
@resultBuilder
enum ModulaHeaderActionGroupBuilder {
    static func buildBlock(_ components: [AnyView]...) -> [AnyView] {
        components.flatMap { $0 }
    }

    static func buildExpression(_ expression: some View) -> [AnyView] {
        [AnyView(expression)]
    }

    static func buildOptional(_ component: [AnyView]?) -> [AnyView] {
        component ?? []
    }

    static func buildEither(first component: [AnyView]) -> [AnyView] {
        component
    }

    static func buildEither(second component: [AnyView]) -> [AnyView] {
        component
    }

    static func buildArray(_ components: [[AnyView]]) -> [AnyView] {
        components.flatMap { $0 }
    }
}

/// The 1×16 separator between two actions in a header group.
struct ModulaHeaderActionDivider: View {
    var body: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.14))
            .frame(width: 1, height: 16)
            .accessibilityHidden(true)
    }
}

/// The iOS 26 passthrough / pre-26 capsule glass behind a header group.
/// (Moved here from `ChatHeaderGlassGroup`, which the migrated sites no
/// longer use: on iOS 26 the toolbar draws a single shared glass capsule
/// around the item; earlier systems get the same capsule from `modulaGlass`,
/// so neither shows a bare glyph beside a separate circle.)
private struct ModulaHeaderActionGroupGlass: ViewModifier {
    var standalone = false

    func body(content: Content) -> some View {
        if standalone {
            content.modulaGlass(in: Capsule(), interactive: true)
        } else if #available(iOS 26.0, *) {
            content
        } else {
            content.modulaGlass(in: Capsule(), interactive: true)
        }
    }
}

struct ModulaHeaderActionGroup: View {
    /// One cell size for every glyph in a header group (Round 60).
    static let cell: CGFloat = 40

    /// A little breathing room between the items (PR 3): the separator stays
    /// between them, so each divider keeps a small gap on both sides.
    static let itemSpacing: CGFloat = 4

    private let items: [AnyView]
    /// Draw the group's own capsule glass instead of relying on the toolbar
    /// (for custom overlay chrome such as the PDF reader top bar, where no
    /// toolbar draws the capsule). Defaults to `false` (toolbar use).
    private let standalone: Bool

    init(standalone: Bool = false, @ModulaHeaderActionGroupBuilder content: () -> [AnyView]) {
        self.items = content()
        self.standalone = standalone
    }

    var body: some View {
        if items.isEmpty {
            EmptyView()
        } else {
            HStack(spacing: Self.itemSpacing) {
                ForEach(items.indices, id: \.self) { index in
                    if index > 0 {
                        ModulaHeaderActionDivider()
                    }
                    items[index]
                        .frame(minWidth: Self.cell, minHeight: Self.cell)
                        .contentShape(Rectangle())
                }
            }
            .buttonStyle(.plain)
            .font(.body.weight(.semibold))
            .foregroundStyle(Color.primary)
            .modifier(ModulaHeaderActionGroupGlass(standalone: standalone))
        }
    }
}
