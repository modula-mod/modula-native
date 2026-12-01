import SwiftUI

/// Round 59: THE hub scaffold. A hub (Chat / In-Mail / Voice) is one screen whose tabs swap their
/// content in place — a quick crossfade, none under Reduce Motion — instead of pushing or replacing
/// navigation screens. One header pattern: the system back button (only where the hub was pushed),
/// the current tab's title inline, and whatever trailing actions the tab adds. One calm background
/// behind every tab; lists inside run transparent over it.
struct ModulaHubScaffold<Page: Hashable, Content: View, Background: View>: View {
    let title: String
    let page: Page
    let content: (Page) -> Content
    let background: () -> Background
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(title: String, page: Page,
         @ViewBuilder content: @escaping (Page) -> Content,
         @ViewBuilder background: @escaping () -> Background) {
        self.title = title
        self.page = page
        self.content = content
        self.background = background
    }

    var body: some View {
        ZStack {
            content(page)
                .id(page)
                .transition(.opacity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: page)
        .scrollContentBackground(.hidden)
        .background { background().ignoresSafeArea() }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}
