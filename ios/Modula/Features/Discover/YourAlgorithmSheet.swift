import SwiftUI

/// P10 — "Your Algorithm" topic controls (IG model): tune which topics you see
/// in Discover and Explore. A topic IS a hashtag in Modula, so each row controls
/// one hashtag. Preferences live on this iPhone only (see `TopicPreferences`) —
/// there is no server-side topic-preferences endpoint yet.
struct YourAlgorithmSheet: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ModulaGlassSheetScaffold(
            title: "Your Algorithm",
            subtitle: "Choose what you see more or less of in Discover and Explore.",
            identifier: "discover.algorithm"
        ) {
            let topics = app.discover.topicsForAlgorithm()
            if topics.isEmpty {
                ModulaEmptyState(
                    title: "No trending topics yet.",
                    message: "Trending topics will appear here once Discover loads.",
                    symbol: "number"
                )
                .padding(.top, 12)
            } else {
                ModulaGlassSheetSection(
                    title: "Trending topics",
                    footer: "Hidden topics return the next time Explore refreshes. Saved on this iPhone."
                ) {
                    ForEach(Array(topics.enumerated()), id: \.element.id) { index, topic in
                        if index > 0 { ModulaGlassRowDivider() }
                        topicRow(topic)
                    }
                }
            }
            if !app.discover.topicPreferences.isEmpty {
                Button("Reset all") {
                    app.discover.resetTopicPreferences()
                    HapticEngine.shared.play(.selection)
                }
                .frame(maxWidth: .infinity, minHeight: 44)
                .accessibilityIdentifier("discover.algorithm.reset")
            }
        }
    }

    private func topicRow(_ topic: DiscoverTopic) -> some View {
        let key = topic.hashtagTag
        let current = app.discover.topicPreference(for: key)
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(HashtagTag.display(key))
                    .font(.body.weight(.medium))
                    .foregroundStyle(.primary)
                if let count = topic.postCountLabel {
                    Text(count)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 8)
            Menu {
                Button {
                    app.discover.setTopicPreference(.more, for: key)
                } label: {
                    Label(TopicPreference.more.title, systemImage: current == .more ? "checkmark" : "arrow.up")
                }
                Button {
                    app.discover.setTopicPreference(nil, for: key)
                } label: {
                    Label("Show normally", systemImage: current == nil ? "checkmark" : "arrow.counterclockwise")
                }
                Button {
                    app.discover.setTopicPreference(.less, for: key)
                } label: {
                    Label(TopicPreference.less.title, systemImage: current == .less ? "checkmark" : "arrow.down")
                }
                Button {
                    app.discover.setTopicPreference(.hidden, for: key)
                } label: {
                    Label(TopicPreference.hidden.title, systemImage: current == .hidden ? "checkmark" : "eye.slash")
                }
            } label: {
                HStack(spacing: 4) {
                    Text(current?.title ?? "Show normally")
                        .font(.subheadline.weight(.semibold))
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption2.weight(.bold))
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 12)
                .frame(height: 34)
                .modulaGlass(in: Capsule(), interactive: true, tint: nil)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("How much of \(HashtagTag.display(key)) to show, currently \(current?.title ?? "normal")")
            .accessibilityIdentifier("discover.algorithm.\(key)")
        }
        .padding(.horizontal, ModulaSpacing.md)
        .padding(.vertical, ModulaSpacing.sm)
    }
}
