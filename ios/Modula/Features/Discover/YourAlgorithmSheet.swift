import SwiftUI

/// P10 — "Your Algorithm" topic controls (IG model): tune which topics you see
/// in Discover and Explore. A topic IS a hashtag in Modula, so each row controls
/// one hashtag. Preferences live on the server (`GET|PUT|DELETE
/// /v1/me/algorithm/topics`, server #364) and the server enforces them in Explore
/// ranking — a hidden topic stays hidden until the viewer changes it. The
/// on-device copy is only the offline fallback cache: when the fetch fails the
/// sheet shows the cached preferences, marked stale.
struct YourAlgorithmSheet: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var restMessage: String?

    var body: some View {
        ModulaGlassSheetScaffold(
            title: "Your Algorithm",
            subtitle: "Choose what you see more or less of in Discover and Explore.",
            identifier: "discover.algorithm"
        ) {
            let topics = app.discover.topicsForAlgorithm()
            if app.discover.topicPreferencesStale {
                Text("Couldn't reach the server — showing your saved preferences. Changes will sync when you're back online.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, ModulaSpacing.md)
                    .accessibilityIdentifier("discover.algorithm.stale")
            }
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
                    footer: "Hidden topics stay hidden until you change them. Saved to your account on the server."
                ) {
                    ForEach(Array(topics.enumerated()), id: \.element.id) { index, topic in
                        if index > 0 { ModulaGlassRowDivider() }
                        topicRow(topic)
                    }
                }
            }
            // Find 401: rest every suggested topic for 24 hours, or one
            // from its row. For You and Explore only; Following untouched,
            // and the Quiet list in Feeds wakes any of them.
            if !topics.isEmpty {
                Button("Rest all shown for 24 hours") {
                    let tags = topics.map(\.hashtagTag)
                    let repository = QuietRegistryRepository(client: app.client)
                    Task {
                        do {
                            try await repository.restAll(tags: tags)
                            restMessage = "Resting for 24 hours in For You and Explore. Wake any of them in Feeds, Quiet list."
                        } catch { restMessage = "Those topics could not rest. Nothing was changed." }
                    }
                    HapticEngine.shared.play(.selection)
                }
                .frame(maxWidth: .infinity, minHeight: 44)
                .accessibilityIdentifier("discover.algorithm.rest-all")
            }
            if let restMessage {
                Text(restMessage).font(.caption).foregroundStyle(.secondary)
                    .padding(.horizontal, ModulaSpacing.md)
                    .accessibilityIdentifier("discover.algorithm.rest-message")
            }
            if !app.discover.topicPreferences.isEmpty {
                Button("Reset all") {
                    Task { await app.discover.resetTopicPreferences() }
                    HapticEngine.shared.play(.selection)
                }
                .frame(maxWidth: .infinity, minHeight: 44)
                .accessibilityIdentifier("discover.algorithm.reset")
            }
        }
        .task {
            await app.discover.loadAlgorithmPreferencesIfNeeded()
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
                    Task { await app.discover.setTopicPreference(.more, for: key) }
                } label: {
                    Label(TopicPreference.more.title, systemImage: current == .more ? "checkmark" : "arrow.up")
                }
                Button {
                    Task { await app.discover.setTopicPreference(nil, for: key) }
                } label: {
                    Label("Show normally", systemImage: current == nil ? "checkmark" : "arrow.counterclockwise")
                }
                Button {
                    Task { await app.discover.setTopicPreference(.less, for: key) }
                } label: {
                    Label(TopicPreference.less.title, systemImage: current == .less ? "checkmark" : "arrow.down")
                }
                Button {
                    Task { await app.discover.setTopicPreference(.hidden, for: key) }
                } label: {
                    Label(TopicPreference.hidden.title, systemImage: current == .hidden ? "checkmark" : "eye.slash")
                }
                Button {
                    let repository = QuietRegistryRepository(client: app.client)
                    Task {
                        do {
                            try await repository.rest(tag: key)
                            restMessage = "\(HashtagTag.display(key)) is resting for 24 hours in For You and Explore."
                        } catch { restMessage = "That topic could not rest. Nothing was changed." }
                    }
                } label: {
                    Label("Rest for 24 hours", systemImage: "moon.zzz")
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
