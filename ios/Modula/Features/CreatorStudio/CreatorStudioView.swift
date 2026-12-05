import SwiftUI

/// Creator Studio home — a place of engagement, not a dashboard.
/// One scroll, in the order a creator works:
/// Create → Needs your reply → Your top posts → Analytics → Monetisation → LIVE.
/// Every number is real or absent; nothing is seeded, estimated or faked.
/// Inspiration (seeded trending topics + news) was deliberately removed:
/// trending is not real yet, and news already lives in Discover/Feeds.
struct CreatorStudioView: View {
    @Environment(AppEnvironment.self) private var app
    @State private var insights: CreatorInsightsResponse?
    @State private var error: String?
    @State private var replies: [ActivityEvent]?
    @State private var repliesError: String?
    @State private var payouts: PayoutsLedgerResponse?
    @State private var payoutsError: String?

    /// Home window is fixed at 28 days; the detail screen offers 7 / 28 / 90.
    private let window = 28

    var body: some View {
        SettingsScrollCanvas {
            createCard
            replyCard
            topPostsCard
            analyticsCard
            monetisationCard
            liveCard
        }
        .navigationTitle("Creator Studio")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
    }

    // MARK: - Create

    private var createCard: some View {
        SettingsGroup(title: "Create", subtitle: "Start something worth measuring") {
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
        }
    }

    private var draftCount: Int {
        app.drafts.posts.count + app.drafts.stories.count
    }

    // MARK: - Needs your reply

    @ViewBuilder
    private var replyCard: some View {
        SettingsGroup(title: "Needs your reply", subtitle: "Comments and mentions on your posts") {
            if let repliesError {
                Text(repliesError).font(.subheadline).foregroundStyle(.secondary)
            } else if let replies {
                if replies.isEmpty {
                    Text("No replies waiting. When someone comments on your posts or mentions you, it'll show up here.")
                        .font(.subheadline).foregroundStyle(.secondary)
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(replies.enumerated()), id: \.element.id) { index, event in
                            replyRow(event)
                            if index < replies.count - 1 { Divider() }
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

    // MARK: - Your top posts

    @ViewBuilder
    private var topPostsCard: some View {
        if let insights {
            let tracked = insights.viewTrackingSince != nil
            SettingsGroup(title: "Your top posts", subtitle: "What's landing, last \(window) days") {
                let top = insights.topPosts.sorted { $0.interactions > $1.interactions }.prefix(3)
                if top.isEmpty {
                    if insights.totals.posts == 0 {
                        Text("You haven't posted yet.")
                            .font(.subheadline.weight(.medium))
                        Text("Your best posts will show up here once you publish.")
                            .font(.subheadline).foregroundStyle(.secondary)
                        SettingsNavigationRow(title: "Create your first post", subtitle: "Text, photos, video and more", symbol: "square.and.pencil") {
                            app.navigation.open(.compose(.post))
                        }
                    } else {
                        Text("No top posts yet.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(top.enumerated()), id: \.element.id) { index, post in
                            topPostRow(post, tracked: tracked)
                            if index < top.count - 1 { Divider() }
                        }
                    }
                }
            }
        }
    }

    private func topPostRow(_ post: CreatorInsightsResponse.TopPost, tracked: Bool) -> some View {
        Button {
            app.navigation.open(.post(post.postId, .root))
        } label: {
            VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
                Text(post.excerpt).font(.subheadline.weight(.medium)).lineLimit(2).foregroundStyle(.primary)
                Text(topPostMeta(post, tracked: tracked)).font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, ModulaSpacing.xs)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func topPostMeta(_ post: CreatorInsightsResponse.TopPost, tracked: Bool) -> String {
        var parts: [String] = []
        if tracked {
            parts.append("\(post.views.formatted()) views")
        }
        parts.append("\(post.likes + post.reactions) likes")
        parts.append("\(post.replies) replies")
        return parts.joined(separator: " · ")
    }

    // MARK: - Analytics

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
    /// (viewTrackingSince). Before that the server returns zeros for the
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

    // MARK: - Monetisation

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
