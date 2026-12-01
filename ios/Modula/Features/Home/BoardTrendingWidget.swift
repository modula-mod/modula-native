import SwiftUI

/// Round 11: Trending widget (in-app Board only, no WidgetKit).
///
/// Data: Discover's trending topics from the server; when there are none, real hashtag counts
/// from posts already loaded on this device (`TrendingTagCounter`), labelled "Seen in your feed".
/// Never invents tags. Tap opens Discover › Topics. Sizes: medium (3 tags), large (6).
struct BoardTrendingFace: View {
    let size: BoardWidgetSize
    @Environment(AppEnvironment.self) private var app: AppEnvironment?
    @State private var localTags: [TrendingTagCounter.Tag] = []

    private var limit: Int { size == .large ? 6 : 3 }

    private var rows: [(label: String, detail: String?)] {
        let topics = app?.discover.topics.items ?? []
        if !topics.isEmpty {
            return topics.prefix(limit).map { ($0.label, $0.postCountLabel) }
        }
        return localTags.prefix(limit).map { ("#\($0.label)", $0.count == 1 ? "1 post" : "\($0.count) posts") }
    }

    private var fromServer: Bool { !(app?.discover.topics.items.isEmpty ?? true) }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            BoardFaceHeader(title: "Trending", symbol: "number", trailing: fromServer || rows.isEmpty ? nil : "Seen in your feed")
            if rows.isEmpty {
                Text("Nothing trending yet")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    HStack(spacing: 8) {
                        Text("\(index + 1)")
                            .font(.system(size: 13, weight: .bold).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 16, alignment: .leading)
                        Text(row.label)
                            .font(.system(size: 15, weight: .semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                        Spacer(minLength: 4)
                        if let detail = row.detail {
                            Text(detail)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
        }
        .padding(BoardMetrics.padding)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(rows.isEmpty ? "Trending, nothing yet" : "Trending: " + rows.map(\.label).joined(separator: ", "))
        .task { await app?.discover.loadIfNeeded(.topics) }
        .task(id: app?.posts.revision ?? 0) {
            guard let app, app.discover.topics.items.isEmpty else { return }
            // Speed (round 16): every new post bumped the revision and re-ran a regex over every
            // loaded post on the main thread while the Board scrolled. Now debounced (a burst of
            // updates costs one scan) and scanned off the main actor.
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            let texts = app.posts.posts.values.compactMap(\.text)
            let tags = await Task.detached(priority: .utility) { TrendingTagCounter.top(from: texts, limit: 6) }.value
            guard !Task.isCancelled, tags != localTags else { return }
            localTags = tags
        }
    }
}
