import SwiftUI

// MARK: - Creator dashboard
//
// The creator's home, rebuilt 2026-12-17 after Andrei's phone screenshot:
// the old screen repeated its own title in a hero banner, clipped the
// black monetisation button against the card edge (the CTA modifier draws
// a fill and no padding, and the label supplied none), and squashed the
// Balance and Subscribers text into pills (SettingsGlassCard pads its
// content by 2pt vertically, and those sections added nothing). Insights
// were a buried row under "Money out", and the whole screen was
// monetisation with no payment provider behind it.
//
// Now: real performance first, then what needs doing, creating, content,
// places, audience, building and money last. Every number comes from a
// route or store that exists in production, or it is absent:
//
// - Performance, breakdown, daily bars and top posts:
//   GET /v1/creator/insights?days=7|28|90 (production settings-v2; the
//   three windows are the server's own INSIGHT_WINDOWS). Post and identity
//   views are deduped one viewer per day and only appear once
//   viewTrackingSince is set; raw impressions are in the server's
//   notTracked list and are named as not measured, never estimated. The
//   window's reach total is deliberately not shown: the server sums daily
//   reach, so a person who looked on three days counts three times and
//   calling that "reach" over 28 days would be a lie. Full Insights keeps
//   its own presentation.
// - Replies waiting: the notifications timeline, via the same
//   CreatorStudioEngagement read Creator Studio uses.
// - Drafts: DraftStore on this device/account. Scheduled: the scheduled
//   posts store's board snapshot (GET /v1/me/scheduled-posts, pending and
//   failed kept apart, "50+" when a page is not a total).
// - Channels you own: ChannelsStore .owned (GET /v1/channels), only while
//   the channel flags are on. Communities only while the live community
//   API flag is on, so a Debug build never opens the local shell from here.
// - Money: GET /v1/creator/monetisation, /subscribers, /subscriptions.
//   Balances are real ledger sums, so a non-empty balance is shown even
//   when payments cannot be accepted; an empty balance then gets no card
//   at all, because "no balance yet" under a shop with no till is noise.
//   Subscribers, priced tiers and every can-subscribe claim use the full
//   canAcceptPayments gate (server-enabled, provider configured and a
//   publishable key), never providerConfigured alone. When the server has
//   monetisation disabled there is no enable button at all: the enable
//   route would only answer CAPABILITY_DISABLED. No payment provider is
//   connected by this screen and nothing here invents earnings.
// - Forge has no door: there is no Forge screen in the app (Product Hub
//   reserves the name for the real submission pipeline). Developer Studio
//   is the real work door and says plainly that its drafts are local.
//
// Sections load independently: a failed insights or money read never
// takes the doors down with it.

/// The windows the production insights route accepts, verified in
/// settings-v2 (INSIGHT_WINDOWS) rather than guessed.
enum CreatorDashboardWindow: Int, CaseIterable, Equatable, Sendable {
    case sevenDays = 7
    case twentyEightDays = 28
    case ninetyDays = 90

    static let standard: CreatorDashboardWindow = .twentyEightDays

    /// Unknown stored values fall back to the standard window instead of
    /// asking the server for a number it would refuse.
    static func stored(_ rawValue: Int) -> CreatorDashboardWindow {
        CreatorDashboardWindow(rawValue: rawValue) ?? .standard
    }

    var days: Int { rawValue }
    var menuLabel: String { "\(days) days" }
    var periodLabel: String { "Last \(days) days" }
    var insightsPath: String { "/v1/creator/insights?days=\(days)" }

    /// Numbers are only shown when they are the window that was asked for.
    func accepts(responseDays: Int) -> Bool { responseDays == days }

    static func failureMessage(requested: CreatorDashboardWindow, showing: CreatorDashboardWindow?) -> String {
        guard let showing else {
            return "Couldn’t load insights for the last \(requested.days) days. Pull to try again."
        }
        if showing == requested {
            return "Couldn’t refresh the last \(requested.days) days. Showing the last copy loaded."
        }
        return "Couldn’t load the last \(requested.days) days. Showing the last \(showing.days) days."
    }
}

/// Pure presentation rules, kept out of the view so the honesty gates are
/// tested rather than eyeballed.
enum CreatorDashboardPresentation {
    /// What the monetisation card may honestly offer. The server switch
    /// comes first: with monetisation disabled server-side the enable
    /// route answers CAPABILITY_DISABLED, so that state has no button and
    /// saves no choice, whatever the stored creator flag says. Payments
    /// being available is always the full canAcceptPayments gate
    /// (enabled, provider configured and a publishable key), so a
    /// configured but disabled or keyless server never reads as a shop.
    enum MonetisationState: Equatable {
        case notEnabledOnServer
        case onPaymentsAvailable
        case onPaymentsUnavailable
        case offPaymentsAvailable
        case offPaymentsUnavailable

        /// Only an enabled server with monetisation still off can be
        /// asked to turn it on.
        var showsEnableButton: Bool {
            self == .offPaymentsAvailable || self == .offPaymentsUnavailable
        }
    }

    static func monetisationState(_ status: MonetisationStatus) -> MonetisationState {
        guard status.monetisationEnabled else { return .notEnabledOnServer }
        if status.creatorEnabled {
            return status.canAcceptPayments ? .onPaymentsAvailable : .onPaymentsUnavailable
        }
        return status.canAcceptPayments ? .offPaymentsAvailable : .offPaymentsUnavailable
    }

    /// A ledger card only when there are real ledger rows. A configured
    /// provider alone gets no empty earnings section, and modula Money
    /// never presents this internal ledger as held money (see MoneyGate).
    static func showsBalance(_ status: MonetisationStatus) -> Bool {
        !status.balances.isEmpty
    }

    /// Subscriptions are not modula Money v1. The section stays invisible
    /// even if tips switch on and whatever rows an old server returns;
    /// bringing subscriptions back is its own decision and slice.
    static func showsSubscribers(_ status: MonetisationStatus, liveCount: Int) -> Bool {
        MoneyGate.subscriptionsVisibleInV1
    }

    /// Tiers likewise: priced subscription tiers are not v1.
    static func showsTiers(_ status: MonetisationStatus) -> Bool {
        MoneyGate.subscriptionsVisibleInV1
    }

    /// Daily bar heights as fractions of the busiest day. All-zero (or an
    /// empty series) returns zeros, and the view shows words instead of a
    /// flat chart pretending to be data.
    static func barFractions(_ values: [Int]) -> [Double] {
        guard let peak = values.max(), peak > 0 else { return values.map { _ in 0 } }
        return values.map { Double(max(0, $0)) / Double(peak) }
    }

    /// Equal-length ends of the window, named in days. The shared trend
    /// helper compares the first half with everything after it, which on
    /// a 7-day window is 3 days against 4 and flatters the later side;
    /// here an odd window leaves its middle day out of both sides, and
    /// the label says exactly how many days were compared. Nil when
    /// there is no baseline to compare against.
    static func trendLabel(_ values: [Int]) -> String? {
        let days = values.count / 2
        guard days > 0 else { return nil }
        let before = values.prefix(days).reduce(0, +)
        let after = values.suffix(days).reduce(0, +)
        guard before > 0 else { return nil }
        let percent = Int((Double(after - before) / Double(before) * 100).rounded())
        let span = days == 1 ? "day" : "\(days) days"
        if percent == 0 { return "Flat in last \(span) vs first \(span)" }
        return "\(percent > 0 ? "Up" : "Down") \(abs(percent))% in last \(span) vs first \(span)"
    }

    /// What view tracking honestly covers, in one line. Nil tracking start
    /// means no view has landed yet, not that tracking is off.
    static func trackingNote(viewTrackingSince: String?, notTracked: [String]) -> String {
        var parts: [String] = []
        if let viewTrackingSince,
           let day = CreatorInsightsResponse.dayFormatter.date(from: viewTrackingSince) {
            parts.append("Views counted since \(day.formatted(date: .abbreviated, time: .omitted)), one viewer a day.")
        } else {
            parts.append("Post and identity views start counting when someone first views them.")
        }
        if notTracked.contains("impressions") {
            parts.append("Raw impressions aren’t measured.")
        }
        return parts.joined(separator: " ")
    }

    /// Only the parts of a top post that actually happened.
    static func topPostMeta(_ post: CreatorInsightsResponse.TopPost) -> String {
        func part(_ count: Int, _ one: String, _ many: String) -> String? {
            count > 0 ? "\(count.formatted()) \(count == 1 ? one : many)" : nil
        }
        let parts = [
            part(post.likes, "like", "likes"),
            part(post.reactions, "reaction", "reactions"),
            part(post.replies, "reply", "replies"),
            part(post.shares, "share", "shares"),
            part(post.saves, "save", "saves"),
            part(post.reposts, "repost", "reposts"),
            part(post.views, "view", "views"),
        ].compactMap { $0 }
        return parts.isEmpty ? "No interactions yet" : parts.joined(separator: " · ")
    }

    static func draftsSubtitle(posts: Int, stories: Int) -> String {
        var parts: [String] = []
        if posts > 0 { parts.append("\(posts) \(posts == 1 ? "post" : "posts")") }
        if stories > 0 { parts.append("\(stories) \(stories == 1 ? "story" : "stories")") }
        return parts.isEmpty ? "Nothing saved yet" : parts.joined(separator: " · ") + " waiting"
    }

    /// A page is not a total: a cursor means the count is a lower bound,
    /// and follower sums over one page are not printed as fact.
    static func channelsSubtitle(count: Int, hasMore: Bool, followers: Int) -> String {
        if count == 0 { return "Start a broadcast channel" }
        if hasMore { return "\(count)+ channels you own" }
        let channels = "\(count) \(count == 1 ? "channel" : "channels") you own"
        return followers > 0 ? "\(channels) · \(followers.formatted()) followers" : channels
    }

    /// Only the first comments and mentions pages are read, so zero with
    /// a cursor left is a lower bound too: older unread replies may exist
    /// beyond those pages, and "none waiting" would be a false zero.
    static func repliesSubtitle(waiting: Int, hasMore: Bool) -> String {
        if waiting == 0 {
            return hasMore
                ? "None unread in the latest replies; older ones may be waiting"
                : "No comments or mentions waiting"
        }
        return "\(waiting)\(hasMore ? "+" : "") \(waiting == 1 && !hasMore ? "reply" : "replies") waiting"
    }
}

struct CreatorDashboardView: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Device view preference only (7, 28 or 90); no account content.
    @AppStorage("creatorDashboard.windowDays")
    private var storedWindowDays = CreatorDashboardWindow.standard.days

    @State private var insights: CreatorInsightsResponse?
    @State private var insightsWindow: CreatorDashboardWindow?
    @State private var insightsError: String?
    @State private var insightsGeneration = 0
    @State private var isLoadingInsights = false

    @State private var replies: CreatorStudioEngagement.LoadedReplies?
    @State private var repliesFailed = false

    @State private var status: MonetisationStatus?
    @State private var subscribers: [CreatorSubscription]?
    @State private var mySubscriptions: [CreatorSubscription]?
    @State private var moneyNotLive = false
    @State private var moneyError: String?
    @State private var isEnabling = false
    @State private var cancellingSubscription: CreatorSubscription?

    @State private var liveGate: LiveBroadcastGate?
    @State private var showsLive = false

    private var service: MonetisationService { MonetisationService(client: app.client) }
    private var selectedWindow: CreatorDashboardWindow { CreatorDashboardWindow.stored(storedWindowDays) }
    private var channelsAvailable: Bool { ChannelFeatureFlags.isEnabled && ChannelAPIFeatureFlags.isEnabled }

    var body: some View {
        SettingsScrollCanvas {
            if app.auth.isSignedIn {
                Text("Your audience, content and earnings — only what modula really measures.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                performanceSection
                nextUpSection
                topPostsSection
                createSection
                contentSection
                placesSection
                audienceSection
                buildingSection
                moneySections
            } else {
                ModulaEmptyState(
                    title: "Sign in to see your dashboard",
                    message: "Your insights, drafts and creator tools belong to your identity.",
                    symbol: "chart.line.uptrend.xyaxis"
                )
            }
        }
        .navigationTitle("Creator dashboard")
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(isPresented: $showsLive) { LiveHostFlow() }
        .task { await load() }
        .modulaRefreshable { await load() }
        .confirmationDialog(
            "Cancel this subscription?",
            isPresented: Binding(
                get: { cancellingSubscription != nil },
                set: { if !$0 { cancellingSubscription = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Cancel subscription", role: .destructive) {
                if let subscription = cancellingSubscription {
                    Task { await cancelSupporting(subscription) }
                }
            }
            Button("Keep it", role: .cancel) {}
        } message: {
            Text("You’ll keep access until the end of the paid month.")
        }
    }

    // MARK: - Shared pieces

    /// SettingsGlassCard pads 2pt vertically, which is exactly how the old
    /// Balance and Subscribers text became pills. Free text and stats in a
    /// group carry their own air; navigation rows already bring theirs.
    private func padded<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 14)
    }

    private func secondaryText(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    // MARK: - Performance

    private var performanceSection: some View {
        SettingsGroup(title: "Performance", subtitle: (insightsWindow ?? selectedWindow).periodLabel) {
            VStack(alignment: .leading, spacing: 0) {
                padded {
                    VStack(alignment: .leading, spacing: ModulaSpacing.md) {
                        windowMenu
                        if let insights {
                            headlineStats(insights)
                            dailyBars(insights)
                            breakdown(insights)
                            Text(CreatorDashboardPresentation.trackingNote(
                                viewTrackingSince: insights.viewTrackingSince,
                                notTracked: insights.notTracked))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            if let insightsError {
                                Text(insightsError).font(.caption).foregroundStyle(.secondary)
                            }
                        } else if let insightsError {
                            secondaryText(insightsError)
                        } else {
                            ProgressView().frame(maxWidth: .infinity, minHeight: 120)
                        }
                    }
                }
                SettingsDivider()
                SettingsNavigationRow(title: "Full insights", subtitle: "Charts, trends and every metric", symbol: "chart.line.uptrend.xyaxis") {
                    app.navigation.open(.settings(.creator(.insights)))
                }
            }
            .animation(reduceMotion ? nil : .snappy, value: insightsWindow)
        }
    }

    private var windowMenu: some View {
        HStack(spacing: ModulaSpacing.sm) {
            Text("Window").font(.subheadline.weight(.medium))
            Spacer(minLength: 0)
            if isLoadingInsights { ProgressView().controlSize(.small) }
            Menu {
                ForEach(CreatorDashboardWindow.allCases, id: \.days) { window in
                    Button {
                        select(window)
                    } label: {
                        if window == selectedWindow {
                            Label(window.menuLabel, systemImage: "checkmark")
                        } else {
                            Text(window.menuLabel)
                        }
                    }
                }
                Divider()
                Button("Reset to \(CreatorDashboardWindow.standard.menuLabel)") {
                    select(.standard)
                }
                .disabled(selectedWindow == .standard)
            } label: {
                HStack(spacing: ModulaSpacing.xxs) {
                    Text(selectedWindow.menuLabel).font(.subheadline)
                    Image(systemName: "chevron.up.chevron.down").font(.caption.weight(.semibold))
                }
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityLabel("Performance window")
            .accessibilityValue(selectedWindow.periodLabel)
            .accessibilityIdentifier("creatorDashboard.window")
        }
    }

    private func select(_ window: CreatorDashboardWindow) {
        storedWindowDays = window.days
        Task { await loadInsights(window) }
    }

    private func headlineStats(_ insights: CreatorInsightsResponse) -> some View {
        // Two by two, never three squeezed across: at large text sizes the
        // grid gives each number its own line instead of truncating it.
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), alignment: .leading)],
                  alignment: .leading, spacing: ModulaSpacing.md) {
            stat(label: "Followers", value: insights.totals.followers.formatted(), trend: nil)
            stat(label: "New followers", value: "+\(insights.totals.newFollowers.formatted())",
                 trend: CreatorDashboardPresentation.trendLabel(insights.series.map(\.newFollowers)))
            stat(label: "Interactions", value: insights.totals.engagement.formatted(),
                 trend: CreatorDashboardPresentation.trendLabel(insights.series.map(\.engagement)))
            stat(label: "Posts", value: insights.totals.posts.formatted(),
                 trend: CreatorDashboardPresentation.trendLabel(insights.series.map(\.posts)))
            if insights.viewTrackingSince != nil {
                stat(label: "Post views", value: insights.totals.postViews.formatted(),
                     trend: CreatorDashboardPresentation.trendLabel(insights.series.map(\.postViews)))
                stat(label: "Identity views", value: insights.totals.profileViews.formatted(),
                     trend: CreatorDashboardPresentation.trendLabel(insights.series.map(\.profileViews)))
            }
        }
    }

    private func stat(label: String, value: String, trend: String?) -> some View {
        VStack(alignment: .leading, spacing: 2) {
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

    /// Interactions a day, straight from the series. An all-zero window
    /// gets words, not a flat chart.
    @ViewBuilder
    private func dailyBars(_ insights: CreatorInsightsResponse) -> some View {
        let values = insights.series.map(\.engagement)
        if values.contains(where: { $0 > 0 }) {
            VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                Text("Interactions a day").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                GeometryReader { geometry in
                    let fractions = CreatorDashboardPresentation.barFractions(values)
                    let gap: CGFloat = fractions.count > 40 ? 1 : 3
                    let width = max(2, (geometry.size.width - gap * CGFloat(max(0, fractions.count - 1))) / CGFloat(max(1, fractions.count)))
                    HStack(alignment: .bottom, spacing: gap) {
                        ForEach(Array(fractions.enumerated()), id: \.offset) { _, fraction in
                            RoundedRectangle(cornerRadius: 2)
                                .fill(app.appearance.liveAccent.opacity(fraction > 0 ? 0.9 : 0.18))
                                .frame(width: width, height: max(3, geometry.size.height * CGFloat(fraction)))
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                }
                .frame(height: 64)
                .accessibilityHidden(true)
                if let first = insights.series.first, let last = insights.series.last {
                    HStack {
                        Text(first.day.formatted(date: .abbreviated, time: .omitted))
                        Spacer()
                        Text(last.day.formatted(date: .abbreviated, time: .omitted))
                    }
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Interactions a day: \(insights.totals.engagement.formatted()) in total, busiest day \((values.max() ?? 0).formatted())")
        } else {
            secondaryText("No interactions in this window yet.")
        }
    }

    private func breakdown(_ insights: CreatorInsightsResponse) -> some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
            breakdownRow("Likes and reactions", insights.totals.likes + insights.totals.reactions)
            breakdownRow("Comments", insights.totals.comments)
            breakdownRow("Shares", insights.totals.shares)
            breakdownRow("Saves", insights.totals.saves)
            breakdownRow("Story views", insights.totals.storyViews)
        }
    }

    private func breakdownRow(_ label: String, _ value: Int) -> some View {
        HStack(spacing: ModulaSpacing.sm) {
            Text(label).font(.subheadline).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value.formatted()).font(.subheadline.weight(.medium).monospacedDigit())
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(label): \(value.formatted())")
    }

    // MARK: - Next up

    private var nextUpSection: some View {
        SettingsGroup(title: "Next up", subtitle: "What is waiting for you") {
            VStack(spacing: 0) {
                SettingsNavigationRow(
                    title: "Replies",
                    subtitle: repliesFailed
                        ? "Couldn’t load replies — pull to try again"
                        : replies.map { CreatorDashboardPresentation.repliesSubtitle(waiting: $0.waiting, hasMore: $0.hasMore) }
                            ?? "Comments and mentions",
                    symbol: "bubble.left.and.bubble.right"
                ) {
                    app.navigation.open(.activity(.all))
                }
                SettingsDivider()
                SettingsNavigationRow(
                    title: "Drafts",
                    subtitle: CreatorDashboardPresentation.draftsSubtitle(
                        posts: app.drafts.posts.count, stories: app.drafts.stories.count),
                    symbol: "doc.text"
                ) {
                    app.navigation.open(.drafts(.root))
                }
                if app.creationCapabilities.scheduledPublish {
                    SettingsDivider()
                    SettingsNavigationRow(title: "Scheduled", subtitle: scheduledSubtitle, symbol: "calendar.badge.clock") {
                        app.navigation.open(.drafts(.root))
                    }
                }
                SettingsDivider()
                SettingsNavigationRow(title: "Creator Studio", subtitle: "Best post, replies and your workbench", symbol: "wand.and.stars") {
                    app.navigation.open(.creatorStudio)
                }
            }
        }
    }

    private var scheduledSubtitle: String {
        if let snapshot = app.scheduledPosts.boardSnapshot {
            var parts: [String] = []
            if !snapshot.pending.isEmpty {
                parts.append("\(snapshot.pendingCountText) pending")
                if let next = snapshot.next {
                    parts.append("next \(next.publishAt.formatted(date: .abbreviated, time: .shortened))")
                }
            }
            if !snapshot.failed.isEmpty {
                parts.append("\(snapshot.failedCountText) failed — needs you")
            }
            return parts.isEmpty ? "Nothing scheduled" : parts.joined(separator: " · ")
        }
        return app.scheduledPosts.boardLoadError == nil
            ? "Posts waiting to publish"
            : "Couldn’t load scheduled posts"
    }

    // MARK: - Top posts

    @ViewBuilder
    private var topPostsSection: some View {
        if let insights, !insights.topPosts.isEmpty {
            SettingsGroup(title: "Top posts", subtitle: (insightsWindow ?? selectedWindow).periodLabel) {
                VStack(spacing: 0) {
                    ForEach(Array(insights.topPosts.enumerated()), id: \.element.id) { index, post in
                        Button {
                            app.navigation.open(.post(post.postId, .root))
                        } label: {
                            HStack(spacing: ModulaSpacing.sm) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(post.excerpt.isEmpty ? "Media post" : post.excerpt)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(.primary)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                    Text(CreatorDashboardPresentation.topPostMeta(post))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 8)
                                Image(systemName: "chevron.right")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.vertical, 12)
                            .frame(minHeight: 52)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(post.excerpt.isEmpty ? "Media post" : post.excerpt). \(CreatorDashboardPresentation.topPostMeta(post))")
                        if index < insights.topPosts.count - 1 { SettingsDivider() }
                    }
                }
            }
        }
    }

    // MARK: - Create

    private var createSection: some View {
        SettingsGroup(title: "Create") {
            padded {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), alignment: .leading)],
                          alignment: .leading, spacing: ModulaSpacing.sm) {
                    createTile("Post", "square.and.pencil") { app.navigation.open(.compose(.post)) }
                    createTile("Photo", "photo") { app.navigation.open(.compose(.photo)) }
                    createTile("Video", "video") { app.navigation.open(.compose(.video)) }
                    createTile("Poll", "chart.bar") { app.navigation.open(.compose(.poll)) }
                    if app.stories.capabilities.create {
                        createTile("Story", "circle.dashed") { app.navigation.open(.stories(.create)) }
                    }
                    if liveGate?.canBroadcast == true {
                        createTile("Go live", "dot.radiowaves.left.and.right") { showsLive = true }
                    }
                }
            }
        }
    }

    private func createTile(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: ModulaSpacing.sm) {
                Image(systemName: symbol).foregroundStyle(app.appearance.liveAccent)
                Text(title).font(.subheadline.weight(.medium)).foregroundStyle(.primary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 14)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 16))
            .contentShape(RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Create \(title.lowercased())")
    }

    // MARK: - Content, places, audience, building

    private var contentSection: some View {
        SettingsGroup(title: "Your content") {
            VStack(spacing: 0) {
                SettingsNavigationRow(title: "Your posts", subtitle: "Everything on your identity", symbol: "text.bubble") {
                    app.navigation.open(.me(.posts))
                }
                SettingsDivider()
                SettingsNavigationRow(title: "Media", subtitle: "Photos and videos you posted", symbol: "photo.on.rectangle") {
                    app.navigation.open(.me(.media))
                }
                SettingsDivider()
                SettingsNavigationRow(title: "Stories", subtitle: "Your story and the people you follow", symbol: "circle.dashed") {
                    app.navigation.open(.stories(.root))
                }
                SettingsDivider()
                SettingsNavigationRow(title: "Saved", subtitle: "Posts you kept", symbol: "bookmark") {
                    app.navigation.open(.saved(.root))
                }
                SettingsDivider()
                SettingsNavigationRow(title: "Collections", subtitle: "Saved posts, organised", symbol: "rectangle.stack") {
                    app.navigation.open(.collections(.root))
                }
            }
        }
    }

    @ViewBuilder
    private var placesSection: some View {
        if channelsAvailable || CommunityAPIFeatureFlags.isEnabled {
            SettingsGroup(title: "Your places") {
                VStack(spacing: 0) {
                    if channelsAvailable {
                        SettingsNavigationRow(title: "Channels", subtitle: ownedChannelsSubtitle, symbol: "megaphone") {
                            app.navigation.open(.channel(.list))
                        }
                        SettingsDivider()
                        SettingsNavigationRow(title: "New channel", subtitle: "Broadcast to people who follow it", symbol: "plus.circle") {
                            app.navigation.open(.channel(.create))
                        }
                    }
                    if CommunityAPIFeatureFlags.isEnabled {
                        if channelsAvailable { SettingsDivider() }
                        SettingsNavigationRow(title: "Communities", subtitle: "Communities, topics and events", symbol: "person.3") {
                            app.navigation.open(.community(.hub))
                        }
                    }
                }
            }
        }
    }

    private var ownedChannelsSubtitle: String {
        guard let list = app.channels.lists[.owned], list.hasLoaded else {
            return "Channels you own and follow"
        }
        return CreatorDashboardPresentation.channelsSubtitle(
            count: list.channels.count,
            hasMore: list.nextCursor != nil,
            followers: list.channels.reduce(0) { $0 + $1.followerCount })
    }

    private var audienceSection: some View {
        SettingsGroup(title: "Audience and identity") {
            VStack(spacing: 0) {
                SettingsNavigationRow(title: "Followers", subtitle: followersSubtitle, symbol: "person.2") {
                    app.navigation.open(.me(.followers))
                }
                SettingsDivider()
                SettingsNavigationRow(title: "Following", subtitle: "People you follow", symbol: "person.crop.circle.badge.checkmark") {
                    app.navigation.open(.me(.following))
                }
                SettingsDivider()
                SettingsNavigationRow(title: "Activity", subtitle: "Every like, follow and reply", symbol: "bell") {
                    app.navigation.open(.activity(.all))
                }
                SettingsDivider()
                SettingsNavigationRow(title: "Edit identity", subtitle: "Name, picture, cover and links", symbol: "person.crop.circle") {
                    app.navigation.open(.me(.edit))
                }
                SettingsDivider()
                SettingsNavigationRow(title: "Verification", subtitle: "Prove this identity is really you", symbol: "checkmark.seal") {
                    app.navigation.open(.settings(.verification))
                }
            }
        }
    }

    private var followersSubtitle: String {
        guard let insights else { return "People who follow you" }
        return "\(insights.totals.followers.formatted()) \(insights.totals.followers == 1 ? "person" : "people")"
    }

    private var buildingSection: some View {
        SettingsGroup(title: "Build on modula", subtitle: "Forge submission isn’t in the app yet — these doors are real today") {
            VStack(spacing: 0) {
                SettingsNavigationRow(title: "Developer Studio", subtitle: "Local module drafts on this iPhone — nothing submitted or published", symbol: "hammer") {
                    app.navigation.open(.developer(.studio))
                }
                SettingsDivider()
                SettingsNavigationRow(title: "Modules", subtitle: "The module catalogue", symbol: "square.grid.2x2") {
                    app.navigation.open(.productHub(.collection(.modules)))
                }
                SettingsDivider()
                SettingsNavigationRow(title: "Installed", subtitle: "What is on your identity", symbol: "arrow.down.circle") {
                    app.navigation.open(.productHub(.collection(.installed)))
                }
                SettingsDivider()
                SettingsNavigationRow(title: "Your modules", subtitle: "Modules on your identity", symbol: "square.grid.3x3") {
                    app.navigation.open(.me(.modules))
                }
            }
        }
    }

    // MARK: - Money

    @ViewBuilder
    private var moneySections: some View {
        if moneyNotLive {
            SettingsGroup(title: "Money") {
                padded {
                    secondaryText("Creator monetisation isn’t live on this server yet, so there are no subscriptions, tips or gifts to show.")
                }
            }
            payoutsAndInvoices
        } else if let status {
            monetisationSection(status)
            balanceSection(status)
            tiersSection(status)
            subscribersSection(status)
            supportingSection(status)
            payoutsAndInvoices
        } else if let moneyError {
            SettingsGroup(title: "Money") {
                padded { secondaryText(moneyError) }
            }
            payoutsAndInvoices
        } else {
            SettingsGroup(title: "Money") {
                padded { ProgressView().frame(maxWidth: .infinity) }
            }
        }
    }

    private var payoutsAndInvoices: some View {
        SettingsGroup(title: "Payouts and invoices") {
            VStack(spacing: 0) {
                SettingsNavigationRow(title: "Payouts", subtitle: "Your creator ledger", symbol: "banknote") {
                    app.navigation.open(.settings(.monetisation(.payouts)))
                }
                SettingsDivider()
                SettingsNavigationRow(title: "Invoices", subtitle: "Billing history", symbol: "doc.richtext") {
                    app.navigation.open(.settings(.monetisation(.invoices)))
                }
            }
        }
    }

    private func monetisationSection(_ status: MonetisationStatus) -> some View {
        let state = CreatorDashboardPresentation.monetisationState(status)
        return SettingsGroup(title: "Creator monetisation") {
            padded {
                VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                    switch state {
                    case .notEnabledOnServer:
                        Label("Monetisation isn’t enabled yet", systemImage: "heart.slash")
                            .font(.subheadline.weight(.semibold))
                        secondaryText("Creator monetisation isn’t enabled on this server yet, so people can’t subscribe, tip or send gifts, and there’s nothing to turn on yet.")
                    case .onPaymentsAvailable:
                        Label("Monetisation is on", systemImage: "checkmark.seal.fill")
                            .font(.subheadline.weight(.semibold))
                        secondaryText("Payments are handled by \(status.provider). People can subscribe, tip and send gifts.")
                        secondaryText("You keep \(Int(status.creatorShare * 100))% of subscriptions and gifts. Tips are yours in full.")
                        payoutsReason(status)
                    case .onPaymentsUnavailable:
                        Label("Monetisation is on", systemImage: "checkmark.seal.fill")
                            .font(.subheadline.weight(.semibold))
                        secondaryText("Payments aren’t available in the app yet, so people can’t subscribe, tip or send gifts. Your choice is saved for when they are.")
                        payoutsReason(status)
                    case .offPaymentsAvailable:
                        Label("Monetisation is off", systemImage: "heart.slash")
                            .font(.subheadline.weight(.semibold))
                        secondaryText("Turn it on so people can subscribe, tip and send gifts. You keep \(Int(status.creatorShare * 100))% of subscriptions and gifts; tips are yours in full.")
                    case .offPaymentsUnavailable:
                        Label("Monetisation is off", systemImage: "heart.slash")
                            .font(.subheadline.weight(.semibold))
                        secondaryText("Payments aren’t available in the app yet, so people can’t subscribe, tip or send gifts. Turning monetisation on now only saves your choice for when they are.")
                    }
                    if state.showsEnableButton {
                        enableButton
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func payoutsReason(_ status: MonetisationStatus) -> some View {
        if !status.payoutsEnabled, let reason = status.payoutsReason {
            secondaryText(reason)
        }
    }

    private var enableButton: some View {
        // The CTA modifier draws the fill and no padding, so the label
        // brings its own: the old button's text sat on the capsule's
        // edge and clipped into the card.
        Button {
            Task { await enable() }
        } label: {
            Group {
                if isEnabling {
                    ProgressView().tint(Color.modulaOnPrimary)
                } else {
                    Text("Turn on creator monetisation")
                        .font(.subheadline.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, minHeight: 52)
            .contentShape(Capsule())
        }
        .modulaPrimaryCTA()
        .disabled(isEnabling)
        .accessibilityIdentifier("monetisation.enable")
    }

    @ViewBuilder
    private func balanceSection(_ status: MonetisationStatus) -> some View {
        if CreatorDashboardPresentation.showsBalance(status) {
            SettingsGroup(title: "Balance") {
                padded {
                    VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                        if status.balances.isEmpty {
                            secondaryText("No earnings yet. Money will show here as it settles in your ledger.")
                        } else {
                            ForEach(status.balances, id: \.currency) { balance in
                                HStack(spacing: ModulaSpacing.sm) {
                                    Text(balance.formattedAmount)
                                        .font(.title3.weight(.semibold).monospacedDigit())
                                    Spacer(minLength: 8)
                                    Text(status.payoutsEnabled ? "Withdrawable" : "In your ledger")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                .accessibilityElement(children: .combine)
                            }
                            if status.payoutsEnabled {
                                secondaryText("Payouts need at least \(SettingsMoney.format(minor: status.payoutThresholdMinor, currency: status.currency)) in the balance.")
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func tiersSection(_ status: MonetisationStatus) -> some View {
        if CreatorDashboardPresentation.showsTiers(status) {
            SettingsGroup(title: "Subscription tiers", subtitle: "Tiers are set by modula. People pay monthly for a tier.") {
                padded {
                    if status.tiers.isEmpty {
                        secondaryText("No tiers are available right now.")
                    } else {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(status.tiers.enumerated()), id: \.element.id) { index, tier in
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: ModulaSpacing.sm) {
                                        Text(tier.name).font(.subheadline.weight(.medium))
                                        Spacer(minLength: 8)
                                        Text("\(tier.formattedPrice) a month")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    if !tier.perks.isEmpty {
                                        Text(tier.perks.joined(separator: " · "))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .padding(.vertical, ModulaSpacing.xs)
                                if index < status.tiers.count - 1 { Divider() }
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func subscribersSection(_ status: MonetisationStatus) -> some View {
        let live = (subscribers ?? []).filter(\.isLive)
        if subscribers != nil,
           CreatorDashboardPresentation.showsSubscribers(status, liveCount: live.count) {
            SettingsGroup(title: "Subscribers") {
                padded {
                    if live.isEmpty {
                        secondaryText("No subscribers yet. When someone subscribes, they’ll show up here.")
                    } else {
                        VStack(alignment: .leading, spacing: 0) {
                            Text("\(live.count) subscriber\(live.count == 1 ? "" : "s") · \(live.filter { $0.status == "active" }.count) active")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .padding(.bottom, ModulaSpacing.xs)
                            ForEach(Array(live.prefix(20).enumerated()), id: \.element.id) { index, subscriber in
                                HStack(spacing: ModulaSpacing.sm) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("@\(subscriber.fanHandle ?? "unknown")").font(.subheadline.weight(.medium))
                                        Text(tierName(for: subscriber.tierId) ?? subscriber.tierId)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 8)
                                    if let since = SettingsISODate.parse(subscriber.createdAt) {
                                        Text("since \(since.formatted(date: .abbreviated, time: .omitted))")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .padding(.vertical, ModulaSpacing.xs)
                                if index < min(live.count, 20) - 1 { Divider() }
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func supportingSection(_ status: MonetisationStatus) -> some View {
        if let mySubscriptions {
            let live = mySubscriptions.filter(\.isLive)
            if !live.isEmpty {
                SettingsGroup(title: "Supporting") {
                    padded {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(live.enumerated()), id: \.element.id) { index, subscription in
                                HStack(spacing: ModulaSpacing.sm) {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text("@\(subscription.creatorHandle ?? "unknown")").font(.subheadline.weight(.medium))
                                        Text(supportingSubtitle(for: subscription, status: status))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 8)
                                    Button("Cancel", role: .destructive) {
                                        cancellingSubscription = subscription
                                    }
                                    .font(.subheadline)
                                    .frame(minHeight: 44)
                                }
                                .padding(.vertical, ModulaSpacing.xs)
                                if index < live.count - 1 { Divider() }
                            }
                        }
                    }
                }
            }
        }
    }

    private func tierName(for tierId: String) -> String? {
        status?.tiers.first { $0.id == tierId }?.name
    }

    private func supportingSubtitle(for subscription: CreatorSubscription, status: MonetisationStatus) -> String {
        let name = tierName(for: subscription.tierId) ?? subscription.tierId
        var parts = [name]
        if let price = status.tiers.first(where: { $0.id == subscription.tierId })?.formattedPrice {
            parts.append("\(price) a month")
        }
        if let periodEnd = subscription.renewsDate {
            let date = periodEnd.formatted(date: .abbreviated, time: .omitted)
            parts.append(subscription.cancelAtPeriodEnd ? "Ends \(date)" : "Renews \(date)")
        }
        return parts.joined(separator: " · ")
    }

    // MARK: - Loading
    //
    // Independent reads, each keeping its last true copy: one failing route
    // is a line of honest text in its own section, never a dead dashboard.

    private func load() async {
        guard app.auth.isSignedIn else { return }
        if liveGate == nil {
            let gate = LiveBroadcastGate(client: app.client)
            await gate.load()
            liveGate = gate
        }
        await loadInsights(selectedWindow)
        do {
            replies = try await CreatorStudioEngagement.loadReplies(client: app.client)
            repliesFailed = false
        } catch {
            if replies == nil { repliesFailed = true }
        }
        if app.creationCapabilities.scheduledPublish {
            await app.scheduledPosts.loadBoardSnapshotIfNeeded()
        }
        if channelsAvailable {
            await app.channels.loadListIfNeeded(.owned)
        }
        await loadMoney()
    }

    /// Generation-guarded and account-bound, exactly like Creator Studio:
    /// a stale window or a departed account can never land on screen.
    private func loadInsights(_ requested: CreatorDashboardWindow) async {
        insightsGeneration += 1
        let generation = insightsGeneration
        isLoadingInsights = true
        defer {
            if generation == insightsGeneration { isLoadingInsights = false }
        }
        guard app.auth.isSignedIn, let binding = await app.client.currentAccountBinding() else {
            insights = nil
            insightsWindow = nil
            return
        }
        guard generation == insightsGeneration else { return }
        do {
            let value = try await app.client.authenticatedJSON(
                "GET", path: requested.insightsPath, expectedAccount: binding)
            let decoded = try GreenfieldValueDecoder.decode(CreatorInsightsResponse.self, from: value)
            guard requested.accepts(responseDays: decoded.days) else {
                throw APIError.invalidResponse
            }
            guard generation == insightsGeneration else { return }
            insights = decoded
            insightsWindow = requested
            insightsError = nil
        } catch APIError.accountChanged {
            guard generation == insightsGeneration else { return }
            insights = nil
            insightsWindow = nil
            insightsError = nil
        } catch {
            guard generation == insightsGeneration else { return }
            insightsError = CreatorDashboardWindow.failureMessage(requested: requested, showing: insightsWindow)
        }
    }

    private func loadMoney() async {
        do {
            async let statusValue = service.status()
            async let subscribersValue = service.subscribers()
            async let mineValue = service.mySubscriptions()
            let loaded = try await (statusValue, subscribersValue, mineValue)
            status = loaded.0
            subscribers = loaded.1
            mySubscriptions = loaded.2
            moneyError = nil
            moneyNotLive = false
        } catch {
            if MonetisationAvailability.isNotLive(error) {
                moneyNotLive = true
                moneyError = nil
            } else if status == nil {
                moneyError = "Couldn’t load monetisation. Pull to try again."
            }
        }
    }

    private func enable() async {
        guard !isEnabling else { return }
        isEnabling = true
        do {
            _ = try await service.enableCreator()
            app.navigation.flash("Creator monetisation is on", symbol: "checkmark")
            await loadMoney()
        } catch {
            app.navigation.flash("Couldn’t turn it on. Try again.", symbol: "exclamationmark.triangle")
        }
        isEnabling = false
    }

    private func cancelSupporting(_ subscription: CreatorSubscription) async {
        cancellingSubscription = nil
        do {
            _ = try await service.cancelSubscription(subscriptionId: subscription.subscriptionId)
            app.navigation.flash("Subscription cancelled", symbol: "star.slash")
            await loadMoney()
        } catch {
            app.navigation.flash("Couldn’t cancel. Try again.", symbol: "exclamationmark.triangle")
        }
    }
}
