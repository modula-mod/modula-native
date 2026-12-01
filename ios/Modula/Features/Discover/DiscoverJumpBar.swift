import SwiftUI

// Round 27: Discover "Jump to" rail. A glass chip strip under the hero that lists only the shelves
// this dashboard actually has, and scrolls straight to one.

enum DiscoverDashboardSection: String, CaseIterable, Identifiable, Sendable {
    case topics, people, reels, mosaic, modules, posts

    var id: String { rawValue }
    var scrollID: String { "discover.section.\(rawValue)" }

    var title: String {
        switch self {
        case .topics: "Topics"
        case .people: "People"
        case .reels: "Reels"
        case .mosaic: "Explore"
        case .modules: "Modules"
        case .posts: "Posts"
        }
    }

    var symbol: String {
        switch self {
        case .topics: "flame.fill"
        case .people: "person.2.fill"
        case .reels: "play.rectangle.fill"
        case .mosaic: "square.grid.2x2.fill"
        case .modules: "shippingbox.fill"
        case .posts: "text.bubble.fill"
        }
    }

    /// Shelves shown, in page order. The rail hides itself below two.
    static func available(topics: Bool, people: Bool, reels: Bool, mosaic: Bool, modules: Bool, posts: Bool) -> [DiscoverDashboardSection] {
        let flags: [DiscoverDashboardSection: Bool] = [.topics: topics, .people: people, .reels: reels, .mosaic: mosaic, .modules: modules, .posts: posts]
        return allCases.filter { flags[$0] == true }
    }
}

struct DiscoverJumpBar: View {
    let sections: [DiscoverDashboardSection]
    let proxy: ScrollViewProxy
    @State private var selected: DiscoverDashboardSection?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if sections.count >= 2 {
            ScrollView(.horizontal) {
                HStack(spacing: 8) {
                    ForEach(sections) { section in
                        ModulaChip(title: section.title, selected: selected == section, symbol: section.symbol, size: .small) {
                            selected = section
                            HapticEngine.shared.play(.selection)
                            withAnimation(reduceMotion ? nil : .snappy(duration: 0.35)) {
                                proxy.scrollTo(section.scrollID, anchor: .top)
                            }
                        }
                        .accessibilityIdentifier("discover.jump.\(section.rawValue)")
                    }
                }
                .padding(.vertical, 2)
            }
            .scrollIndicators(.hidden)
            .modulaEdgeToEdgeRail()
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Jump to")
            .accessibilityIdentifier("discover.jump")
        }
    }
}
