import SwiftUI

/// Round 18: the Discover search field's hint rolls through what you can search for
/// ("people", "#topics", "posts", "modules"), with the word sliding up every few seconds.
/// Still with Reduce Motion; paused off screen because it's driven by the view's own task.
enum DiscoverSearchHints {
    static let words = ["people", "#topics", "posts", "modules"]
    static let interval: Duration = .seconds(2.8)

    static func word(at index: Int) -> String {
        guard !words.isEmpty else { return "" }
        return words[((index % words.count) + words.count) % words.count]
    }
}

struct DiscoverSearchRollingHint: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var index = 0

    var body: some View {
        HStack(spacing: 4) {
            Text("Search")
            Text(verbatim: DiscoverSearchHints.word(at: index))
                .fontWeight(.semibold)
                .id(index)
                .transition(reduceMotion ? AnyTransition.opacity : AnyTransition.asymmetric(
                    insertion: .move(edge: .bottom).combined(with: .opacity),
                    removal: .move(edge: .top).combined(with: .opacity)))
        }
        .font(.subheadline)
        .fixedSize()
        .clipped()
        .accessibilityHidden(true)
        .task {
            guard !reduceMotion else { return }
            while !Task.isCancelled {
                try? await Task.sleep(for: DiscoverSearchHints.interval)
                if Task.isCancelled { break }
                withAnimation(.spring(response: 0.42, dampingFraction: 0.82)) { index += 1 }
            }
        }
    }
}
