import SwiftUI

/// The Performance windows Creator Studio may ask for: exactly the two
/// `days` values this screen already requested before the choice existed
/// (7 for the best post, 28 for Performance). No 90 days here — the server
/// bound for this surface has not been verified, and a picker must not
/// invent a contract. The stored value is only this raw number: a device
/// view preference with no account content, ids, names or history.
enum CreatorPerformanceWindow: Int, CaseIterable, Equatable, Sendable {
    case sevenDays = 7
    case twentyEightDays = 28

    /// The window Performance always showed before the choice existed.
    static let standard: CreatorPerformanceWindow = .twentyEightDays

    /// Unknown stored values (an older or newer build, a hand-edited
    /// default) fall back to the standard window rather than asking the
    /// server for a number this screen never verified.
    static func stored(_ rawValue: Int) -> CreatorPerformanceWindow {
        CreatorPerformanceWindow(rawValue: rawValue) ?? .standard
    }

    var days: Int { rawValue }
    var menuLabel: String { "\(days) days" }
    var periodLabel: String { "Last \(days) days" }
    var insightsPath: String { "/v1/creator/insights?days=\(days)" }

    /// The response carries its own `days`; numbers are only shown when
    /// they are the window that was asked for, so a label can never sit
    /// over another window's totals and trends.
    func accepts(responseDays: Int) -> Bool { responseDays == days }

    /// Failure copy names both windows when they differ: the last true
    /// copy stays on screen under its own label, never relabelled as the
    /// window that failed.
    static func failureMessage(requested: CreatorPerformanceWindow, showing: CreatorPerformanceWindow?) -> String {
        guard let showing else {
            return "Couldn’t load insights for the last \(requested.days) days. Pull to try again."
        }
        if showing == requested {
            return "Couldn’t refresh the last \(requested.days) days. Showing the last copy loaded."
        }
        return "Couldn’t load the last \(requested.days) days. Showing the last \(showing.days) days."
    }
}

/// Creator Studio home — a workbench, not a dashboard (UI inspiration pack §3.1).
/// Order a creator works: Next up → Your best post → Ask your Moliboo →
/// Performance → Money (only when MoneyGate allows it) → LIVE.
/// Every number is real or absent; nothing is seeded, estimated or faked.
/// If a section has no data it does not appear; it is never shown as a zero
/// with an apology. Inspiration (seeded trending topics + news) was
/// deliberately removed: trending is not real yet, and news already lives
/// in Discover/Feeds.
struct CreatorStudioView: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Device view preference only (7 or 28); see CreatorPerformanceWindow.
    @AppStorage("creatorStudio.performanceWindowDays")
    private var storedWindowDays = CreatorPerformanceWindow.standard.days
    @State private var insights: CreatorInsightsResponse?
    /// The window `insights` actually belongs to. Labels follow this, not
    /// the menu, so totals and trends can never be mislabelled while a
    /// different window loads or fails.
    @State private var insightsWindow: CreatorPerformanceWindow?
    @State private var performanceGeneration = 0
    @State private var isLoadingPerformance = false
    @State private var weekInsights: CreatorInsightsResponse?
    @State private var error: String?
    @State private var replies: CreatorStudioEngagement.LoadedReplies?
    @State private var repliesError: String?
    @State private var payouts: PayoutsLedgerResponse?
    @State private var payoutsError: String?
    @State private var moneyStatus: MonetisationStatus?
    @State private var moneyFetchedAt: Date?

    private var moneyVisibility: MoneyVisibility {
        MoneyGate.ownPanel(
            status: moneyStatus, fetchedAt: moneyFetchedAt,
            developerMode: SettingsEligibility.currentDeveloperMode)
    }
    /// LIVE follows the server capability probe, exactly like the
    /// Command Center / Reels Go Live entries — never a hardcoded claim.
    @State private var liveGate: LiveBroadcastGate?
    @State private var showsLive = false

    /// Performance is 7 or 28 days, 28 by default; the best-post window
    /// stays 7 days whatever Performance shows.
    private var selectedWindow: CreatorPerformanceWindow {
        CreatorPerformanceWindow.stored(storedWindowDays)
    }

    var body: some View {
        SettingsScrollCanvas {
            nextUpCard
            bestPostCard
            molibooCard
            performanceCard
            monetisationCard
            liveCard
        }
        .navigationTitle("Creator Studio")
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(isPresented: $showsLive) { LiveHostFlow() }
        .task(id: moneyIdentityKey(app)) { moneyStatus = nil; moneyFetchedAt = nil; payouts = nil; await load() }
        .modulaRefreshable { await load() }
    }

    // MARK: - Next up

    private var nextUpCard: some View {
        SettingsGroup(title: "Next up", subtitle: nextUpSubtitle) {
            VStack(spacing: 0) {
                ModulaListRow(title: "Create a post", subtitle: "Text, photos, video and more", symbol: "square.and.pencil", action: {
                    app.navigation.open(.compose(.post))
                }, style: .settingsTile)
                if draftCount > 0 {
                    SettingsDivider()
                    ModulaListRow(title: "Drafts", subtitle: "\(draftCount) waiting", symbol: "doc.text", action: {
                        app.navigation.open(.drafts(.root))
                    }, style: .settingsTile)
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
                    ModulaListRow(title: "See all activity", subtitle: "Every like, follow and reply", symbol: "bell", action: {
                        app.navigation.open(.activity(.all))
                    }, style: .settingsTile)
                }
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
    }

    private var nextUpSubtitle: String {
        // Drafts are waiting too: the card listed "Drafts — 1 waiting"
        // directly above "Nothing waiting" because this counted replies only.
        var parts: [String] = []
        if draftCount > 0 {
            parts.append("\(draftCount) \(draftCount == 1 ? "draft" : "drafts")")
        }
        if let replies, replies.waiting > 0 {
            let count = replies.hasMore ? "\(replies.waiting)+" : "\(replies.waiting)"
            parts.append("\(count) \(replies.waiting == 1 ? "reply" : "replies")")
        }
        if parts.isEmpty { return replies == nil ? "Create, reply, grow" : "Nothing waiting — create something" }
        return parts.joined(separator: " · ") + " waiting"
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
            ModulaListRow(title: "Open your Moliboo world", subtitle: "Double-tap your Moliboo to chat", symbol: "pawprint", action: {
                app.navigation.open(.settings(.moliboo))
            }, style: .settingsTile)
        }
    }

    // MARK: - Performance

    /// One honest strip, not a grid of zeros: only metrics the app actually
    /// measures. Post views, reach and profile views appear only once view
    /// tracking has started (viewTrackingSince); before that they are
    /// absent, not zero, and there is no "not tracked yet" apology copy.
    /// Trends use the existing first-half vs second-half helper, labelled
    /// as such — a previous-period comparison needs a server offset
    /// parameter that does not exist yet.
    private var performanceCard: some View {
        // The subtitle is the window of the numbers below it when there
        // are numbers; only an empty card follows the menu.
        SettingsGroup(title: "Performance", subtitle: (insightsWindow ?? selectedWindow).periodLabel) {
            VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                performanceWindowMenu
                if let insights {
                    HStack(spacing: ModulaSpacing.gutter) {
                        headlineStat(label: "Posts", value: insights.totals.posts.formatted(), trend: trendShort(insights.series.map(\.posts)))
                        headlineStat(label: "Interactions", value: insights.totals.engagement.formatted(), trend: trendShort(insights.series.map(\.engagement)))
                        headlineStat(label: "New followers", value: "+\(insights.totals.newFollowers.formatted())", trend: trendShort(insights.series.map(\.newFollowers)))
                    }
                    if insights.viewTrackingSince != nil {
                        HStack(spacing: ModulaSpacing.gutter) {
                            headlineStat(label: "Post views", value: insights.totals.postViews.formatted(), trend: trendShort(insights.series.map(\.postViews)))
                            headlineStat(label: "Reach", value: insights.totals.reach.formatted(), trend: trendShort(insights.series.map(\.reach)))
                            headlineStat(label: "Identity views", value: insights.totals.profileViews.formatted(), trend: trendShort(insights.series.map(\.profileViews)))
                        }
                    }
                    if let error {
                        Text(error).font(.caption).foregroundStyle(.secondary)
                    }
                    ModulaListRow(title: "View analytics", subtitle: "Charts, trends and top posts", symbol: "chart.line.uptrend.xyaxis", action: {
                        app.navigation.open(.settings(.creator(.insights)))
                    }, style: .settingsTile)
                } else if let error {
                    ModulaEmptyState(title: "Insights unavailable", message: error, symbol: "chart.xyaxis.line")
                } else {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 240)
                }
            }
            .animation(reduceMotion ? nil : .snappy, value: insightsWindow)
        }
    }

    /// A visible menu, never a gesture: the two verified windows, with
    /// the reset beside the choice it resets.
    private var performanceWindowMenu: some View {
        HStack(spacing: ModulaSpacing.sm) {
            Text("Window").font(.subheadline.weight(.medium))
            Spacer(minLength: 0)
            if isLoadingPerformance {
                ProgressView().controlSize(.small)
            }
            Menu {
                ForEach(CreatorPerformanceWindow.allCases, id: \.days) { window in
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
                Button("Reset to \(CreatorPerformanceWindow.standard.menuLabel)") {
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
        }
    }

    private func select(_ window: CreatorPerformanceWindow) {
        storedWindowDays = window.days
        Task { await loadPerformance(window) }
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

    /// Money through MoneyGate, the same decision as the dashboard and
    /// panel: absent for a normal user until tips are real (loading and
    /// failed reads included, and a minor in any build), the marked
    /// not-working preview with no amounts or actions in DEBUG, and only
    /// live the real provider, ledger and payouts/invoices rows. Finance
    /// bookkeeping is a separate module, untouched here.
    @ViewBuilder
    private var monetisationCard: some View {
        switch moneyVisibility {
        case .hidden:
            EmptyView()
        case .developerPreview:
            SettingsGroup(title: "Money") {
                VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                    MoneyDeveloperBanner()
                    Text("Tips only, when payments are real. No balance, payouts, invoices or actions in this preview.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
        case .live:
            liveMonetisationCard
        }
    }

    private var liveMonetisationCard: some View {
        SettingsGroup(title: "Money", subtitle: "Tips and payouts") {
            VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                if let payouts {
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
                ModulaListRow(title: "Payouts", subtitle: payoutsSubtitle, symbol: "banknote", action: {
                    app.navigation.open(.settings(.monetisation(.payouts)))
                }, style: .settingsTile)
                ModulaListRow(title: "Invoices", subtitle: "Billing history", symbol: "doc.richtext", action: {
                    app.navigation.open(.settings(.monetisation(.invoices)))
                }, style: .settingsTile)
            }
        }
    }

    /// One Payouts row: the server's real status/reason is its subtitle,
    /// not a second checklist row with the same title above it.
    private var payoutsSubtitle: String {
        guard let payouts else { return "Creator balance" }
        if payouts.payoutsEnabled {
            return payouts.provider.map { "Enabled via \($0)" } ?? "Enabled"
        }
        return payouts.reason ?? "Not available yet"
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
                if liveGate?.canBroadcast == true {
                    ModulaListRow(title: "Go Live", subtitle: "Live video to your followers", symbol: "dot.radiowaves.left.and.right", action: {
                        showsLive = true
                    }, style: .settingsTile)
                } else if liveGate != nil {
                    // Live exists (broadcaster, viewer, /v1/live/*); this
                    // server simply has it switched off. Say that, not
                    // that Modula has no live-streaming.
                    Text("Live streaming isn’t enabled on this server yet.")
                        .font(.subheadline).foregroundStyle(.secondary)
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
                ModulaListRow(title: "Voice calls", subtitle: "Talk live, one to one", symbol: "phone", action: {
                    app.navigation.open(.messages(.calls))
                }, style: .settingsTile)
            }
        }
    }

    // MARK: - Loading

    private func load() async {
        guard app.auth.isSignedIn else { error = "Sign in to see your Studio."; return }
        if liveGate == nil {
            let gate = LiveBroadcastGate(client: app.client)
            await gate.load()
            liveGate = gate
        }
        await loadPerformance(selectedWindow)
        do {
            let value = try await app.client.authenticatedJSON("GET", path: CreatorPerformanceWindow.sevenDays.insightsPath)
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
        (moneyStatus, moneyFetchedAt) = await loadMoneyStatus(app)
        guard moneyVisibility == .live else {
            payouts = nil; payoutsError = nil; return
        }
        do {
            let value = try await app.client.authenticatedJSON("GET", path: "/v1/creator/payouts")
            payouts = try GreenfieldValueDecoder.decode(PayoutsLedgerResponse.self, from: value)
            payoutsError = nil
        } catch {
            if payouts == nil { self.payoutsError = "Couldn’t load payouts. Pull to try again." }
        }
    }

    /// One window's insights, generation-guarded: choosing another
    /// window (or refreshing) supersedes any load still in flight, and a
    /// stale response is dropped rather than shown under a new label.
    /// The account binding is captured before the request, so an identity
    /// change mid-flight clears instead of keeping the previous copy.
    private func loadPerformance(_ requested: CreatorPerformanceWindow) async {
        performanceGeneration += 1
        let generation = performanceGeneration
        isLoadingPerformance = true
        defer {
            if generation == performanceGeneration { isLoadingPerformance = false }
        }
        guard app.auth.isSignedIn else {
            insights = nil; insightsWindow = nil
            error = "Sign in to see your Studio."; return
        }
        let binding = await app.client.currentAccountBinding()
        guard generation == performanceGeneration else { return }
        guard let binding else {
            insights = nil; insightsWindow = nil
            error = "Sign in to see your Studio."; return
        }
        do {
            let value = try await app.client.authenticatedJSON(
                "GET", path: requested.insightsPath, expectedAccount: binding
            )
            let decoded = try GreenfieldValueDecoder.decode(CreatorInsightsResponse.self, from: value)
            guard requested.accepts(responseDays: decoded.days) else {
                throw APIError.invalidResponse
            }
            guard generation == performanceGeneration else { return }
            insights = decoded
            insightsWindow = requested
            error = nil
        } catch APIError.accountChanged {
            guard generation == performanceGeneration else { return }
            insights = nil
            insightsWindow = nil
            error = nil
        } catch {
            guard generation == performanceGeneration else { return }
            // The last true copy stays, labelled with its own window.
            self.error = CreatorPerformanceWindow.failureMessage(requested: requested, showing: insightsWindow)
        }
    }
}
