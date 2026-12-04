import SwiftUI

/// Creator Studio home: one scroll — Analytics summary, Inspiration preview,
/// LIVE, Monetisation, "Start creating". Each section is real data or an
/// honest empty/disabled state, never an estimate. Detail screens are the
/// existing creator views (Insights, Payouts, Invoices), reused, not rebuilt.
struct CreatorStudioView: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.openURL) private var openURL
    @State private var insights: CreatorInsightsResponse?
    @State private var error: String?
    @State private var topics: [DiscoverTopic] = []
    @State private var news: [StudioNewsItem] = []
    @State private var payouts: PayoutsLedgerResponse?
    @State private var payoutsError: String?

    /// Home window is fixed at 28 days; the detail screen offers 7 / 28 / 90.
    private let window = 28

    var body: some View {
        SettingsScrollCanvas {
            analyticsCard
            inspirationPreview
            liveCard
            monetisationCard
            startCreatingCard
        }
        .navigationTitle("Creator Studio")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
    }

    // MARK: - Analytics (Step 1)

    @ViewBuilder
    private var analyticsCard: some View {
        if let insights {
            SettingsGroup(title: "Analytics", subtitle: analyticsSubtitle(insights)) {
                VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                    viewReachRow(insights)
                    let columns = ModulaGrid.columns(2, spacing: ModulaSpacing.gutter)
                    LazyVGrid(columns: columns, spacing: ModulaSpacing.gutter) {
                        SettingsStatChip(label: "Likes & reactions", value: (insights.totals.likes + insights.totals.reactions).formatted(), symbol: "heart")
                        SettingsStatChip(label: "Comments", value: insights.totals.comments.formatted(), symbol: "bubble.left")
                        SettingsStatChip(label: "Shares & saves", value: (insights.totals.shares + insights.totals.saves).formatted(), symbol: "square.and.arrow.up")
                        SettingsStatChip(label: "New followers", value: "+\(insights.totals.newFollowers.formatted())", symbol: "person.badge.plus")
                        SettingsStatChip(label: "Posts", value: insights.totals.posts.formatted(), symbol: "square.and.pencil")
                        SettingsStatChip(label: "Story views", value: insights.totals.storyViews.formatted(), symbol: "play.rectangle")
                    }
                    SettingsNavigationRow(title: "View analytics", subtitle: "Charts, trends and top posts", symbol: "chart.line.uptrend.xyaxis") {
                        app.navigation.open(.settings(.creator(.insights)))
                    }
                    if !insights.notTracked.isEmpty {
                        SettingsAPIFootnote(text: "Modula doesn’t track \(CreatorInsightsView.untrackedLabel(insights.notTracked)), so they aren’t shown or estimated.")
                    }
                }
            }
        } else if let error {
            ModulaEmptyState(title: "Insights unavailable", message: error, symbol: "chart.xyaxis.line")
        } else {
            ProgressView().frame(maxWidth: .infinity, minHeight: 240)
        }
    }

    /// Post views, profile views and reach are real now (deduped, one viewer
    /// per post/profile per day) — but only from the first recorded view
    /// (`viewTrackingSince`). Before that the server returns zeros for the
    /// untracked period, so show "Not tracked yet" instead of 0.
    @ViewBuilder
    private func viewReachRow(_ insights: CreatorInsightsResponse) -> some View {
        if insights.viewTrackingSince == nil {
            VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
                Text("Post views, profile views and reach aren’t tracked yet.")
                    .font(.subheadline).foregroundStyle(.secondary)
                Text("They’ll appear here once someone views your posts or profile.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        } else {
            HStack(spacing: ModulaSpacing.gutter) {
                headlineStat(label: "Post views", value: insights.totals.postViews.formatted())
                headlineStat(label: "Profile views", value: insights.totals.profileViews.formatted())
                headlineStat(label: "Reach", value: insights.totals.reach.formatted())
            }
            if let since = SettingsISODate.parse(insights.viewTrackingSince) {
                Text("Tracked since \(since.formatted(date: .abbreviated, time: .omitted))")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func headlineStat(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).font(.title2.weight(.semibold).monospacedDigit())
            Text(label).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(label): \(value)")
    }

    private func analyticsSubtitle(_ insights: CreatorInsightsResponse) -> String {
        let postViewTrend = CreatorInsightsResponse.trend(insights.series.map(\.postViews))
        if let postViewTrend, insights.viewTrackingSince != nil {
            return CreatorInsightsView.trendLabel(postViewTrend)
        }
        let engagementTrend = CreatorInsightsResponse.trend(insights.series.map(\.engagement))
        if let engagementTrend {
            return CreatorInsightsView.trendLabel(engagementTrend)
        }
        return "Last \(window) days"
    }

    private func load() async {
        guard app.auth.isSignedIn else { error = "Sign in to see your Studio."; return }
        do {
            let value = try await app.client.authenticatedJSON("GET", path: "/v1/creator/insights?days=\(window)")
            insights = try GreenfieldValueDecoder.decode(CreatorInsightsResponse.self, from: value)
            error = nil
        } catch {
            if insights == nil { self.error = "Couldn’t load insights. Pull to try again." }
        }
        async let previewTopics = CreatorStudioInspirationData.loadTopics(client: app.client)
        async let previewNews = CreatorStudioInspirationData.loadNews(client: app.client, limit: 3)
        topics = await previewTopics
        news = await previewNews
        do {
            let value = try await app.client.authenticatedJSON("GET", path: "/v1/creator/payouts")
            payouts = try GreenfieldValueDecoder.decode(PayoutsLedgerResponse.self, from: value)
            payoutsError = nil
        } catch {
            if payouts == nil { self.payoutsError = "Couldn’t load payouts. Pull to try again." }
        }
    }

    // MARK: - Monetisation (Step 4)

    private var monetisationCard: some View {
        SettingsGroup(title: "Monetisation", subtitle: "Earnings and payouts") {
            VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                if let payouts {
                    if payouts.payoutsEnabled {
                        Text("Payouts are enabled\(payouts.provider.map { " via \($0)" } ?? "").")
                            .font(.subheadline.weight(.medium))
                    } else {
                        Text(payouts.reason ?? "Payouts aren’t available yet.")
                            .font(.subheadline.weight(.medium))
                        Text("There’s no payment provider connected yet, so earnings can’t be paid out.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                } else if let payoutsError {
                    Text(payoutsError).font(.subheadline).foregroundStyle(.secondary)
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
                SettingsNavigationRow(title: "Payouts", subtitle: "Creator balance", symbol: "banknote") {
                    app.navigation.open(.settings(.monetisation(.payouts)))
                }
                SettingsNavigationRow(title: "Invoices", subtitle: "Billing history", symbol: "doc.richtext") {
                    app.navigation.open(.settings(.monetisation(.invoices)))
                }
            }
        }
    }

    private var startCreatingCard: some View {
        SettingsGroup(title: "Start creating", subtitle: "Turn today into something worth measuring") {
            SettingsNavigationRow(title: "Create a post", subtitle: "Text, photos, video and more", symbol: "square.and.pencil") {
                app.navigation.open(.compose(.post))
            }
        }
    }

    // MARK: - LIVE (Step 3)

    private var liveCard: some View {
        SettingsGroup(title: "LIVE", subtitle: "Go live with your audience") {
            VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                Text("There’s no live-streaming in Modula yet.")
                    .font(.subheadline.weight(.medium))
                Text("When it arrives, you’ll be able to stream to your followers from here. Until then, the closest thing is a voice call.")
                    .font(.subheadline).foregroundStyle(.secondary)
                SettingsNavigationRow(title: "Voice calls", subtitle: "Talk live, one to one", symbol: "phone") {
                    app.navigation.open(.messages(.calls))
                }
            }
        }
    }

    // MARK: - Inspiration preview (Step 2)

    @ViewBuilder
    private var inspirationPreview: some View {
        SettingsGroup(title: "Inspiration", subtitle: "Trending on Modula · Week Summary") {
            VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                if topics.isEmpty && news.isEmpty {
                    Text("Inspiration isn’t available right now.")
                        .font(.subheadline).foregroundStyle(.secondary)
                } else {
                    ForEach(Array(topics.prefix(3).enumerated()), id: \.element.id) { index, topic in
                        Button {
                            app.navigation.open(.search(.section(.topics, topic.query)))
                        } label: {
                            HStack(spacing: ModulaSpacing.sm) {
                                Text("\(index + 1)").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary).frame(width: 20)
                                Text(topic.label).font(.subheadline.weight(.medium)).foregroundStyle(.primary)
                                Spacer(minLength: 0)
                                if let count = topic.postCountLabel {
                                    Text(count).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    if !topics.isEmpty && !news.isEmpty { Divider() }
                    ForEach(news.prefix(3)) { item in
                        Button {
                            openURL(item.url)
                        } label: {
                            VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
                                Text(item.title).font(.subheadline.weight(.medium)).lineLimit(2).foregroundStyle(.primary)
                                if let source = item.sourceName, !source.isEmpty {
                                    Text(source).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                SettingsNavigationRow(title: "See all inspiration", subtitle: "Trending topics and the week’s news", symbol: "lightbulb") {
                    app.navigation.open(.creatorStudioInspiration)
                }
            }
        }
    }
}
