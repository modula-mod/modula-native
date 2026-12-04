import SwiftUI

/// Creator Studio › Inspiration: trending topics (ranked by posts on Modula)
/// above the Week Summary news. Topics are seeded/static — there is no live
/// trending computation yet — so the screen says so instead of implying
/// live ranks. News taps open in the Modula in-app browser.
struct CreatorStudioInspirationView: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.openURL) private var openURL
    @State private var topics: [DiscoverTopic] = []
    @State private var news: [StudioNewsItem] = []
    @State private var error: String?
    @State private var loaded = false

    var body: some View {
        SettingsScrollCanvas {
            if loaded {
                trendingSection
                newsSection
            } else if let error {
                ModulaEmptyState(title: "Inspiration unavailable", message: error, symbol: "lightbulb")
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 240)
            }
        }
        .navigationTitle("Inspiration")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
    }

    private var trendingSection: some View {
        SettingsGroup(title: "Trending on Modula", subtitle: "Ranked by posts on Modula") {
            if topics.isEmpty {
                Text("No trending topics right now.")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(topics.enumerated()), id: \.element.id) { index, topic in
                        Button {
                            app.navigation.open(.search(.section(.topics, topic.query)))
                        } label: {
                            HStack(alignment: .top, spacing: ModulaSpacing.sm) {
                                Text("\(index + 1)").font(.headline.monospacedDigit()).foregroundStyle(.secondary).frame(width: 20)
                                VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
                                    Text(topic.label).font(.subheadline.weight(.medium)).foregroundStyle(.primary)
                                    if let count = topic.postCountLabel {
                                        Text(count).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                            }
                            .padding(.vertical, ModulaSpacing.xs)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if index < topics.count - 1 { Divider() }
                    }
                }
            }
            SettingsAPIFootnote(text: "Topics are seeded for now — live trending computation hasn’t landed yet, so ranks change only when the list is updated.")
        }
    }

    private var newsSection: some View {
        SettingsGroup(title: "Week Summary", subtitle: "BBC headlines from the past week, newest first") {
            if news.isEmpty {
                Text("No news items this week.")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(news.enumerated()), id: \.element.id) { index, item in
                        newsRow(item)
                        if index < news.count - 1 { Divider() }
                    }
                }
            }
        }
    }

    private func newsRow(_ item: StudioNewsItem) -> some View {
        Button {
            openURL(item.url)
        } label: {
            HStack(alignment: .top, spacing: ModulaSpacing.sm) {
                VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
                    Text(item.title).font(.subheadline.weight(.medium)).lineLimit(3).foregroundStyle(.primary)
                    if let summary = item.summary, !summary.isEmpty {
                        Text(summary).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                    Text(newsByline(item)).font(.caption2).foregroundStyle(.tertiary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(.vertical, ModulaSpacing.xs)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func newsByline(_ item: StudioNewsItem) -> String {
        var parts: [String] = []
        if let source = item.sourceName, !source.isEmpty { parts.append(source) }
        if let date = item.publishedAt { parts.append(date.formatted(date: .abbreviated, time: .omitted)) }
        return parts.joined(separator: " · ")
    }

    private func load() async {
        do {
            let dashboard = try await GreenfieldDiscoverRepository(client: app.client).dashboard()
            let page = try await GreenfieldFeedsRepository(client: app.client).items(feedID: "week-summary", cursor: nil)
            topics = dashboard.topics
            news = Array(page.items.compactMap { item in
                guard case .news(let news) = item.payload else { return nil }
                return news
            }.prefix(5))
            error = nil
            loaded = true
        } catch {
            if !loaded { self.error = "Couldn’t load inspiration. Pull to try again." }
        }
    }
}
