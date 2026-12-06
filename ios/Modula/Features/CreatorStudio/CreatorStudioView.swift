import SwiftUI

/// Creator Studio home — a workbench, not a dashboard (UI inspiration pack §3.1).
/// Order a creator works: Next up → Your best post → Ask your Moliboo →
/// Performance → Inspiration → Monetisation → LIVE.
/// Every number is real or absent; nothing is seeded, estimated or faked.
/// If a section has no data it does not appear; it is never shown as a zero
/// with an apology. Inspiration previews the trending topics and the
/// news of the week, with the full detail on the Inspiration screen.
struct CreatorStudioView: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.openURL) private var openURL
    @State private var insights: CreatorInsightsResponse?
    @State private var weekInsights: CreatorInsightsResponse?
    @State private var error: String?
    @State private var topics: [DiscoverTopic] = []
    @State private var news: [NewsItem] = []
    @State private var replies: CreatorStudioEngagement.LoadedReplies?
    @State private var repliesError: String?
    @State private var payouts: PayoutsLedgerResponse?
    @State private var payoutsError: String?

    /// Home window is fixed at 28 days; the best-post window is 7 days.
    /// The detail screen offers 7 / 28 / 90.
    private let window = 28
    private let weekWindow = 7

    var body: some View {
        SettingsScrollCanvas {
            nextUpCard
            bestPostCard
            molibooCard
            performanceCard
            inspirationPreview
            monetisationCard
            liveCard
        }
        .navigationTitle("Creator Studio")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
    }

    // MARK: - Next up

    private var nextUpCard: some View {
        SettingsGroup(title: "Next up", subtitle: nextUpSubtitle) {
            VStack(spacing: 0) {
                SettingsNavigationRow(title: "Create a post", subtitle: "Text, photos, video and more", symbol: "square.and.pencil") {
                    app.navigation.open(.compose(.post))
                }
                if draftCount > 0 {
                    SettingsDivider()
                    SettingsNavigationRow(title: "Drafts", subtitle: "\(draftCount) waiting", symbol: "doc.text") {
                        app.navigation.open(.drafts(.root))
                    }
                }
            }
            SettingsDivider()
            if let repliesError {
                Text(repliesError).font(.subheadline).foregroundStyle(.secondary)
            } else if let replies {
                if replies.items.isEmpty {
                    Text("No replies waiting. When someone comments on your posts or mentions you, it'll show up here.")
                        .font(.subheadline).foregroundStyle(.secondary)
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(replies.items.enumerated()), id: \.element.id) { index, event in
                            replyRow(event)
                            if index < replies.items.count - 1 { Divider() }
                        }
                    }
                    SettingsDivider()
                    SettingsNavigationRow(title: "See all activity", subtitle: "Every like, follow and reply", symbol: "bell") {
                        app.navigation.open(.activity(.all))
                    }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
    }

    private var nextUpSubtitle: String {
        guard let replies else { return "Create, reply, grow" }
        if replies.waiting == 0 { return "Nothing waiting — create something" }
        let count = replies.hasMore ? "\(replies.waiting)+" : "\(replies.waiting)"
        return "\(count) \(replies.waiting == 1 ? "reply" : "replies") waiting"
    }

    private var draftCount: Int {
        app.drafts.posts.count + app.drafts.stories.count
    }

    private func replyRow(_ event: ActivityEvent) -> some View {
        Button {
            Task { await app.activity.markRead(event, mode: .all) }
            if let route = event.destination.route {
                app.navigation.open(route)
            }
        } label: {
            HStack(alignment: .top, spacing: ModulaSpacing.sm) {
                if !event.isRead {
                    Circle().fill(app.appearance.liveAccent).frame(width: 8, height: 8).padding(.top, 6)
                }
                VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
                    HStack(spacing: ModulaSpacing.xxs) {
                        Text(replyActorNames(event)).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Spacer(minLength: 0)
                        Text(event.createdAt.formatted(.relative(presentation: .named))).font(.caption2).foregroundStyle(.tertiary)
                    }
                    Text(event.descriptionText).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                    if let preview = event.preview?.text, !preview.isEmpty {
                        Text(preview).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary).padding(.top, 2)
            }
            .padding(.vertical, ModulaSpacing.xs)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(event.voiceOverSummary)
    }

    private func replyActorNames(_ event: ActivityEvent) -> String {
        let names = event.primaryActors.map(\.accessibilityName)
        switch names.count {
        case 0: return "Someone"
        case 1: return names[0]
        case 2: return "\(names[0]) and \(names[1])"
        default: return "\(names[0]) and \(names.count - 1) others"
        }
    }

    // MARK: - Your best post this week

    /// The single best post of the last 7 days, with why it worked and one
    /// suggested action. Hidden entirely when there is no post with any
    /// interaction this week — a best post with zero interactions is not
    /// a best post.
    @ViewBuilder
    private var bestPostCard: some View {
        if let best = bestPostThisWeek {
            SettingsGroup(title: "Your best post", subtitle: "This week — what's landing") {
                VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                    Button {
                        app.navigation.open(.post(best.postId, .root))
                    } label: {
                        VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
                            Text(best.excerpt.isEmpty ? "Media post" : best.excerpt)
                                .font(.subheadline.weight(.medium)).lineLimit(2).foregroundStyle(.primary)
                            Text(bestPostMeta(best)).font(.caption).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    HStack(spacing: ModulaSpacing.sm) {
                        Button {
                            Task { await reshare(best) }
                        } label: {
                            Label("Reshare", systemImage: "square.and.arrow.up")
                        }
                        .buttonStyle(.bordered)
                        Button {
                            app.navigation.open(.post(best.postId, .root))
                        } label: {
                            Label("Reply", systemImage: "bubble.left")
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
        }
    }

    private var bestPostThisWeek: CreatorInsightsResponse.TopPost? {
        guard let weekInsights else { return nil }
        let best = weekInsights.topPosts.sorted { $0.interactions > $1.interactions }.first
        guard let best, best.interactions > 0 else { return nil }
        return best
    }

    /// Why it worked, in numbers: only the parts that actually happened.
    private func bestPostMeta(_ post: CreatorInsightsResponse.TopPost) -> String {
        var parts: [String] = []
        if post.shares > 0 { parts.append("\(post.shares.formatted()) shares") }
        if post.saves > 0 { parts.append("\(post.saves.formatted()) saves") }
        if post.replies > 0 { parts.append("\(post.replies.formatted()) replies") }
        if post.likes + post.reactions > 0 { parts.append("\((post.likes + post.reactions).formatted()) likes") }
        if post.views > 0 { parts.append("\(post.views.formatted()) views") }
        return parts.joined(separator: " · ")
    }

    private func reshare(_ post: CreatorInsightsResponse.TopPost) async {
        do {
            let full = try await GreenfieldPostRepository(client: app.client).post(id: post.postId)
            PostSharing.share(full, app: app)
        } catch {
            app.navigation.flash("Couldn't load that post", symbol: "exclamationmark.triangle")
        }
    }

    // MARK: - Ask your Moliboo

    private var molibooCard: some View {
        SettingsGroup(title: "Ask your Moliboo", subtitle: "Your Moliboo chats with you — ask it for a post idea") {
            SettingsNavigationRow(title: "Open your Moliboo world", subtitle: "Double-tap your Moliboo to chat", symbol: "pawprint") {
                app.navigation.open(.settings(.moliboo))
            }
        }
    }

    // MARK: - Performance

    /// One honest strip, not a grid of zeros: only metrics the app actually
    /// measures. Post views, reach and profile views appear only once view
    /// tracking has started (viewTrackingSince); before that they are
    /// absent, not zero, and there is no "not tracked yet" apology copy.
    /// Trends use the existing first-half vs second-half helper, labelled
    /// as such — a previous-28-days comparison needs a server offset
    /// parameter that does not exist yet.
    @ViewBuilder
    private var performanceCard: some View {
        if let insights {
            SettingsGroup(title: "Performance", subtitle: "Last \(window) days") {
                VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                    HStack(spacing: ModulaSpacing.gutter) {
                        headlineStat(label: "Posts", value: insights.totals.posts.formatted(), trend: trendShort(insights.series.map(\.posts)))
                        headlineStat(label: "Interactions", value: insights.totals.engagement.formatted(), trend: trendShort(insights.series.map(\.engagement)))
                        headlineStat(label: "New followers", value: "+\(insights.totals.newFollowers.formatted())", trend: trendShort(insights.series.map(\.newFollowers)))
                    }
                    if insights.viewTrackingSince != nil {
                        HStack(spacing: ModulaSpacing.gutter) {
                            headlineStat(label: "Post views", value: insights.totals.postViews.formatted(), trend: trendShort(insights.series.map(\.postViews)))
                            headlineStat(label: "Reach", value: insights.totals.reach.formatted(), trend: trendShort(insights.series.map(\.reach)))
                            headlineStat(label: "Profile views", value: insights.totals.profileViews.formatted(), trend: trendShort(insights.series.map(\.profileViews)))
                        }
                    }
                    SettingsNavigationRow(title: "View analytics", subtitle: "Charts, trends and top posts", symbol: "chart.line.uptrend.xyaxis") {
                        app.navigation.open(.settings(.creator(.insights)))
                    }
                }
            }
        } else if let error {
            ModulaEmptyState(title: "Insights unavailable", message: error, symbol: "chart.xyaxis.line")
        } else {
            ProgressView().frame(maxWidth: .infinity, minHeight: 240)
        }
    }

    private func headlineStat(label: String, value: String, trend: String?) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value).font(.title2.weight(.semibold).monospacedDigit())
            Text(label).font(.caption).foregroundStyle(.secondary)
            if let trend {
                Text(trend).font(.caption2).foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(label): \(value)\(trend.map { ", \($0)" } ?? "")")
    }

    private func trendShort(_ values: [Int]) -> String? {
        guard let change = CreatorInsightsResponse.trend(values) else { return nil }
        let percent = Int((change * 100).rounded())
        if percent == 0 { return "Flat vs first half" }
        return "\(percent > 0 ? "Up" : "Down") \(abs(percent))% vs first half"
    }

    // MARK: - Monetisation

    /// Eligibility as a checklist with real state, not a dead end: payouts
    /// on/off with the server's reason verbatim while disabled, provider
    /// status, and the real balance. Each locked item's next step is the
    /// Payouts page below.
    private var monetisationCard: some View {
        SettingsGroup(title: "Monetisation", subtitle: "Earnings and payouts") {
            VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                if let payouts {
                    checklistRow(
                        title: "Payouts",
                        subtitle: payouts.payoutsEnabled
                            ? (payouts.provider.map { "Enabled via \($0)" } ?? "Enabled")
                            : (payouts.reason ?? "Not available yet"),
                        symbol: "banknote",
                        ok: payouts.payoutsEnabled
                    )
                    if let provider = payouts.provider {
                        checklistRow(title: "Provider", subtitle: provider, symbol: "creditcard", ok: true)
                    } else {
                        checklistRow(title: "Provider", subtitle: "No provider connected", symbol: "creditcard", ok: false)
                    }
                    ForEach(payouts.balances) { balance in
                        HStack(spacing: ModulaSpacing.sm) {
                            Image(systemName: "banknote").foregroundStyle(.secondary).frame(width: 28)
                            VStack(alignment: .leading, spacing: 1) {
                                Text("Balance (\(balance.currency))").font(.subheadline.weight(.medium))
                                Text(SettingsMoney.format(minor: balance.amountMinor, currency: balance.currency))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 0)
                        }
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

    private func checklistRow(title: String, subtitle: String, symbol: String, ok: Bool) -> some View {
        HStack(spacing: ModulaSpacing.sm) {
            Image(systemName: symbol).foregroundStyle(.secondary).frame(width: 28)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.subheadline.weight(.medium))
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: ok ? "checkmark.circle.fill" : "circle")
                .foregroundStyle(ok ? app.appearance.liveAccent : Color(uiColor: .tertiaryLabel))
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title): \(subtitle)")
    }

    // MARK: - LIVE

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
                    ForEach(news.prefix(3), id: \.url) { item in
                        Button {
                            openURL(item.url)
                        } label: {
                            VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
                                Text(item.title).font(.subheadline.weight(.medium)).lineLimit(2).foregroundStyle(.primary)
                                if !item.sourceName.isEmpty {
                                    Text(item.sourceName).font(.caption).foregroundStyle(.secondary)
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

    // MARK: - Loading

    private func load() async {
        guard app.auth.isSignedIn else { error = "Sign in to see your Studio."; return }
        do {
            let value = try await app.client.authenticatedJSON("GET", path: "/v1/creator/insights?days=\(window)")
            insights = try GreenfieldValueDecoder.decode(CreatorInsightsResponse.self, from: value)
            error = nil
        } catch {
            if insights == nil { self.error = "Couldn’t load insights. Pull to try again." }
        }
        do {
        async let previewTopics = CreatorStudioInspirationData.loadTopics(client: app.client)
        async let previewNews = CreatorStudioInspirationData.loadNews(client: app.client, limit: 3)
        topics = await previewTopics
        news = await previewNews
            let value = try await app.client.authenticatedJSON("GET", path: "/v1/creator/insights?days=\(weekWindow)")
            weekInsights = try GreenfieldValueDecoder.decode(CreatorInsightsResponse.self, from: value)
        } catch {
            weekInsights = nil
        }
        do {
            replies = try await CreatorStudioEngagement.loadReplies(client: app.client)
            repliesError = nil
        } catch {
            if replies == nil { self.repliesError = "Couldn’t load replies. Pull to try again." }
        }
        do {
            let value = try await app.client.authenticatedJSON("GET", path: "/v1/creator/payouts")
            payouts = try GreenfieldValueDecoder.decode(PayoutsLedgerResponse.self, from: value)
            payoutsError = nil
        } catch {
            if payouts == nil { self.payoutsError = "Couldn’t load payouts. Pull to try again." }
        }
    }
}
