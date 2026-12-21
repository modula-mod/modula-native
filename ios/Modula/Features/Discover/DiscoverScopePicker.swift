import SwiftUI

/// Unified Liquid Glass scope strip for Discover (Andrei, 2026-12-21):
/// one scrollable row of labelled glass pills replacing the old segmented bar
/// + duplicate below-hero jump strip. Matches Activity's ActivityChipBar
/// recipe — accent-tinted interactive glass when selected, plain interactive
/// glass when unselected, never clear so labels stay crisp over ModulaEdgeBlur
/// in both Light Mode and Dark Mode.
struct DiscoverScopePicker: View {
    let selection: DiscoverRoute
    var compact: Bool = false
    var onSelect: (DiscoverRoute) -> Void
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(DiscoverRoute.allCases, id: \.self) { route in
                        pill(for: route)
                            .id(route)
                    }
                }
                .padding(.horizontal, ModulaLayout.contentInset)
                .padding(.vertical, 8)
            }
            .onChange(of: selection) { _, next in
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) {
                    proxy.scrollTo(next, anchor: .center)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Discover scope")
        .accessibilityIdentifier("discover.scope-picker")
    }

    private func pill(for route: DiscoverRoute) -> some View {
        let selected = selection == route
        let accent = app.appearance.liveAccent
        return Button {
            guard route != selection else { return }
            HapticEngine.shared.play(.selection)
            onSelect(route)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: symbol(route))
                    .font(.caption.weight(.semibold))
                Text(title(route))
                    .font(.footnote.weight(selected ? .semibold : .regular))
                    .lineLimit(1)
            }
            .foregroundStyle(selected ? Color.primary : Color.secondary)
            .padding(.horizontal, 13)
            .frame(minHeight: 34)
            .modulaGlass(
                in: Capsule(),
                interactive: true,
                tint: selected ? accent : nil,
                neverClear: true
            )
            .contentShape(Capsule())
        }
        .buttonStyle(ModulaPressStyle(scale: 0.95, haptic: nil))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("discover.scope.\(route.rawValue)")
    }

    private func title(_ route: DiscoverRoute) -> String {
        switch route {
        case .trending: "Trending"
        case .explore: "Explore"
        case .people: "People"
        case .topics: "Topics"
        case .posts: "Posts"
        case .modules: "Modules"
        }
    }

    private func symbol(_ route: DiscoverRoute) -> String {
        switch route {
        case .trending: "flame.fill"
        case .explore: "square.grid.2x2.fill"
        case .people: "person.2.fill"
        case .topics: "number"
        case .posts: "text.bubble.fill"
        case .modules: "shippingbox.fill"
        }
    }
}
