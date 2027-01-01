import Accessibility
import Charts
import SwiftUI

// MARK: - Creator Insights (`/v1/creator/insights`)

/// Real activity, read calmly. One chart leads — the chosen metric, its
/// total for the period and which way it moved — then the period's totals
/// as plain rows in one card, then the top posts. No grid of grey slabs,
/// no full-saturation bars: the chart is drawn in the live theme's accent
/// pulled towards its canvas, with only the busiest day at full strength,
/// so a red accent stays red without shouting in any of the eight themes.
///
/// The request carries no acting-identity header, so these numbers are
/// always the personal identity's; the page names that identity rather
/// than letting a company identity appear to own them.
struct CreatorInsightsView: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColour
    @ModulaLivePalette private var palette
    @State private var window = 28
    @State private var insights: CreatorInsightsResponse?
    /// The period `insights` was actually loaded for. Changing the period
    /// never relabels the previous period's numbers while the new ones
    /// are on their way — that relabel was the jump.
    @State private var loadedWindow: Int?
    @State private var error: String?
    @State private var metric: Metric = .engagement
    /// Find 368: the raw axis date from scrubbing the chart. It is only
    /// ever matched back to a day the server actually sent; a day that
    /// was not sent is absent, never interpolated or shown as zero.
    @State private var selectedRawDay: Date?
    /// Find 203 (narrow slice): the chart grows with Dynamic Type,
    /// bounded so accessibility sizes do not push the page apart.
    @ScaledMetric(relativeTo: .body) private var scaledChartHeight: CGFloat = 180
    private var chartHeight: CGFloat { min(260, max(180, scaledChartHeight)) }

    enum Metric: String, CaseIterable, Identifiable {
        case engagement = "Engagement", followers = "New followers", comments = "Comments", storyViews = "Story views", postViews = "Post views", profileViews = "Identity views", reach = "Reach"
        var id: String { rawValue }
        func value(_ point: CreatorInsightsResponse.Point) -> Int {
            switch self {
            case .engagement: point.engagement
            case .followers: point.newFollowers
            case .comments: point.comments
            case .storyViews: point.storyViews
            case .postViews: point.postViews
            case .profileViews: point.profileViews
            case .reach: point.reach
            }
        }

        /// View metrics only exist once view tracking has started;
        /// until then they are not offered at all — no zero charts,
        /// no apology.
        var requiresViewTracking: Bool {
            switch self {
            case .postViews, .profileViews, .reach: true
            default: false
            }
        }
    }

    var body: some View {
        SettingsScrollCanvas {
            VStack(alignment: .leading, spacing: 4) {
                Text("Your activity")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(palette.primary)
                    .accessibilityAddTraits(.isHeader)
                Text(identityLine)
                    .font(.subheadline)
                    .foregroundStyle(palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ModulaSegmentedControl("Period", selection: $window, segments: [(7, "7 days"), (28, "28 days"), (90, "90 days")])
            if let insights, loadedWindow == window {
                chart(insights)
                totals(insights)
                topPosts(insights)
                SettingsAPIFootnote(text: "Counted from real activity on your posts and identity, excluding your own. modula doesn’t track \(Self.untrackedLabel(insights.notTracked)), so they aren’t shown or estimated.")
            } else if let error, loadedWindow == nil {
                ModulaEmptyState(
                    title: "Insights unavailable",
                    message: error,
                    symbol: "chart.xyaxis.line",
                    primaryTitle: app.auth.isSignedIn ? "Try Again" : nil,
                    primaryAction: app.auth.isSignedIn ? { Task { await load() } } : nil,
                    fillsHeight: false
                )
                .frame(maxWidth: .infinity, minHeight: 240)
            } else {
                // The shape of what is coming, at a stable height, so the
                // period control never moves under the finger.
                ModulaSkeletonCards(cards: 3, height: 96)
                    .frame(maxWidth: .infinity, minHeight: 320, alignment: .top)
                    .accessibilityLabel("Loading insights")
            }
        }
        .navigationTitle("Insights")
        .navigationBarTitleDisplayMode(.inline)
        // A selection from another metric or period must not snap
        // silently onto this one. These live at the root, not inside
        // chart(): changing the period removes the chart subtree in
        // the same update, so a handler in there may never fire.
        .onChange(of: metric) { _, _ in selectedRawDay = nil }
        .onChange(of: window) { _, _ in selectedRawDay = nil }
        .task(id: window) { await load() }
        .modulaRefreshable { await load() }
    }

    private var identityLine: String {
        guard let account = app.auth.account else { return "Sign in to see activity on your identity." }
        if app.actingActor.actingActorId != nil {
            return "Your personal identity, @\(account.primaryHandle). Insights do not follow the identity you are acting as."
        }
        return "@\(account.primaryHandle), counted from real activity."
    }

    nonisolated static func untrackedLabel(_ keys: [String]) -> String {
        let names = keys.map { key -> String in
            switch key {
            case "impressions": "impressions"
            case "profileViews": "identity views"
            case "reach": "reach"
            default: key
            }
        }
        return ListFormatter.localizedString(byJoining: names)
    }

    /// The period's totals as rows in one card: label, then the number.
    /// A number is here only when the server counted it.
    private func totals(_ insights: CreatorInsightsResponse) -> some View {
        var rows: [(String, String)] = [
            ("Followers", insights.totals.followers.formatted()),
            ("New followers", "+\(insights.totals.newFollowers.formatted())"),
            ("Likes & reactions", (insights.totals.likes + insights.totals.reactions).formatted()),
            ("Comments", insights.totals.comments.formatted()),
            ("Shares & saves", (insights.totals.shares + insights.totals.saves).formatted()),
            ("Posts", insights.totals.posts.formatted()),
        ]
        if insights.viewTrackingSince != nil {
            rows += [
                ("Post views", insights.totals.postViews.formatted()),
                ("Identity views", insights.totals.profileViews.formatted()),
                ("Reach", insights.totals.reach.formatted()),
            ]
        }
        return SettingsGroup(title: "Totals", subtitle: "Followers is the total today; the rest are this period's.") {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    HStack(spacing: ModulaSpacing.sm) {
                        Text(row.0).foregroundStyle(palette.primary)
                        Spacer(minLength: 8)
                        Text(row.1)
                            .font(.body.weight(.semibold).monospacedDigit())
                            .foregroundStyle(palette.primary)
                    }
                    .frame(minHeight: 48)
                    .accessibilityElement(children: .combine)
                    if index < rows.count - 1 { Divider() }
                }
            }
        }
    }

    /// Metrics the chart picker offers: view metrics only once view
    /// tracking has started. No tile may display a metric the app
    /// does not measure.
    private func availableMetrics(_ insights: CreatorInsightsResponse) -> [Metric] {
        Metric.allCases.filter { !$0.requiresViewTracking || insights.viewTrackingSince != nil }
    }

    /// Theme-true chart ink: the live accent eased towards the theme
    /// canvas for ordinary days, the accent itself only for the busiest.
    /// Increased contrast gives up the tint entirely and draws in ink.
    private func barColour(peak: Bool) -> Color {
        if contrast == .increased { return peak ? palette.primary : palette.secondary }
        return peak ? palette.accent : palette.accent.mix(with: palette.canvas, by: 0.45)
    }

    private func chart(_ insights: CreatorInsightsResponse) -> some View {
        // A metric the new period does not offer falls back to engagement
        // for drawing; the picker below only ever offers real metrics.
        let shown = availableMetrics(insights).contains(metric) ? metric : .engagement
        let values = insights.series.map(shown.value)
        let total = values.reduce(0, +)
        let peak = values.max() ?? 0
        let trend = CreatorInsightsResponse.trend(values)
        // Find 368: only days with a real parsed date can be inspected,
        // in day order so Previous/Next walk the records themselves.
        // View metrics before tracking started are untracked, not
        // zero, so those days are not inspectable for those metrics.
        let trackingStart = shown.requiresViewTracking
            ? insights.viewTrackingSince.flatMap { ModulaISODate.parse($0) ?? CreatorInsightsResponse.dayFormatter.date(from: $0) }
            : nil
        let realDays = insights.series
            .filter { record in record.day != .distantPast && (trackingStart.map { start in record.day.addingTimeInterval(86_400) > start } ?? true) }
            .sorted { $0.day < $1.day }
        let selectedIndex = selectedRawDay.flatMap { Self.nearestIndex(days: realDays.map(\.day), to: $0) }
        let selected = selectedIndex.map { realDays[$0] }
        return SettingsGroup(title: shown.rawValue) {
            VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                HStack(alignment: .firstTextBaseline, spacing: ModulaSpacing.sm) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(total.formatted())
                            .font(.largeTitle.weight(.semibold).monospacedDigit())
                            .foregroundStyle(palette.primary)
                            .contentTransition(.numericText())
                        Text(trend.map { Self.trendLabel($0) } ?? "Daily, \(window) days")
                            .font(.caption)
                            .foregroundStyle(palette.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Picker("Metric", selection: $metric) {
                        ForEach(availableMetrics(insights)) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.menu)
                    // Find 260 (this surface): Voice Control names that
                    // match what is on screen, plus the natural alternative.
                    .accessibilityInputLabels(["Metric", "Choose metric"])
                    .accessibilityIdentifier("settings.insights.metric")
                }
                .padding(.top, 8)
                // Find 79 (narrow slice): say what the number is. Only
                // engagement has a definition in this code (the sum in
                // CreatorInsightsResponse.Point); the rest are named
                // server counts, so no definition is invented for them.
                Text(shown == .engagement
                     ? "Engagement counts likes, reactions, comments, shares and saves, by day. A day modula did not send is absent, not zero."
                     : "Daily \(shown.rawValue.lowercased()) as counted by modula. A day modula did not send is absent, not zero.")
                    .font(.caption)
                    .foregroundStyle(palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if total == 0 {
                    // Same height as the chart, so an empty metric does not
                    // collapse the page under the reader.
                    Text("Nothing yet in this period. Activity shows up here as soon as it happens.")
                        .font(.subheadline)
                        .foregroundStyle(palette.secondary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, minHeight: chartHeight)
                } else {
                    Chart {
                        ForEach(insights.series) { point in
                            BarMark(
                                x: .value("Day", point.day, unit: .day),
                                y: .value(shown.rawValue, shown.value(point))
                            )
                            .foregroundStyle(barColour(peak: shown.value(point) == peak && peak > 0))
                            .cornerRadius(3)
                            // Find 561: the busiest day is not colour alone.
                            if differentiateWithoutColour, peak > 0, shown.value(point) == peak {
                                PointMark(
                                    x: .value("Day", point.day, unit: .day),
                                    y: .value(shown.rawValue, shown.value(point))
                                )
                                .symbol(.diamond)
                                .foregroundStyle(palette.primary)
                            }
                        }
                        // Find 368: the rule sits on the real day the
                        // scrub matched, not on the raw finger position.
                        if let selected {
                            RuleMark(x: .value("Day", selected.day, unit: .day))
                                .foregroundStyle(palette.primary.opacity(0.55))
                                .lineStyle(StrokeStyle(lineWidth: 1))
                            PointMark(
                                x: .value("Day", selected.day, unit: .day),
                                y: .value(shown.rawValue, shown.value(selected))
                            )
                            .symbol(.circle)
                            .foregroundStyle(palette.primary)
                        }
                    }
                    .chartXSelection(value: $selectedRawDay)
                    .chartYAxis {
                        AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) {
                            AxisGridLine().foregroundStyle(palette.separator)
                            AxisValueLabel().foregroundStyle(palette.secondary)
                        }
                    }
                    .chartXAxis {
                        AxisMarks(values: .automatic(desiredCount: 4)) {
                            AxisValueLabel(format: .dateTime.day().month(.abbreviated))
                                .foregroundStyle(palette.secondary)
                        }
                    }
                    .frame(height: chartHeight)
                    // Find 562: a real Audio Graph descriptor from the
                    // same records the bars draw, not a label summary.
                    .accessibilityChartDescriptor(CreatorInsightsChartDescriptor(
                        metric: shown.rawValue,
                        days: insights.series.filter { $0.day != .distantPast }
                            .map { (Self.chartDayLabel($0.day), shown.value($0)) },
                        total: total, peak: peak, window: window))
                    dayInspector(realDays: realDays, selectedIndex: selectedIndex, shown: shown)
                }
            }
            .padding(.bottom, 8)
            // Metric and period changes settle, they do not replay a
            // grow-from-zero reveal over numbers already read.
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: shown)
        }
    }

    /// Find 368 + 260: scrubbing is never the only way in. The readout
    /// names the exact day and count below the chart (no annotation to
    /// clip at large text), and plain Previous/Next taps — speakable by
    /// Voice Control — walk only the days the server sent.
    @ViewBuilder
    private func dayInspector(realDays: [CreatorInsightsResponse.Point], selectedIndex: Int?, shown: Metric) -> some View {
        if let selectedIndex, realDays.indices.contains(selectedIndex) {
            let point = realDays[selectedIndex]
            VStack(alignment: .leading, spacing: 6) {
                Text("\(Self.chartDayLabel(point.day)) — \(shown.value(point).formatted()) \(shown.rawValue.lowercased())")
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(palette.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("settings.insights.selectedDay")
                HStack(spacing: ModulaSpacing.sm) {
                    Button("Previous day") {
                        if let index = Self.steppedIndex(count: realDays.count, current: selectedIndex, step: -1) {
                            selectedRawDay = realDays[index].day
                        }
                    }
                    .disabled(selectedIndex == 0)
                    .accessibilityInputLabels(["Previous day", "Earlier day"])
                    Button("Next day") {
                        if let index = Self.steppedIndex(count: realDays.count, current: selectedIndex, step: 1) {
                            selectedRawDay = realDays[index].day
                        }
                    }
                    .disabled(selectedIndex == realDays.count - 1)
                    .accessibilityInputLabels(["Next day", "Later day"])
                    Spacer(minLength: 8)
                    Button("Clear") { selectedRawDay = nil }
                        .accessibilityInputLabels(["Clear", "Clear selected day"])
                }
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 44)
            }
        } else if let last = realDays.last {
            Button("Inspect a day") { selectedRawDay = last.day }
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: 44)
                .accessibilityHint("Shows one day at a time, starting with the most recent day modula sent. You can also scrub the chart.")
                .accessibilityInputLabels(["Inspect a day", "Inspect days"])
                .accessibilityIdentifier("settings.insights.inspect")
        }
    }

    /// Nearest real day to a raw scrub position; nil when there are no
    /// real days. Ties keep the earlier day, so the match is stable.
    nonisolated static func nearestIndex(days: [Date], to raw: Date) -> Int? {
        guard !days.isEmpty else { return nil }
        var best = 0
        for index in days.indices.dropFirst()
        where abs(days[index].timeIntervalSince(raw)) < abs(days[best].timeIntervalSince(raw)) {
            best = index
        }
        return best
    }

    /// One step inside the real records, or nil at either end — never
    /// wraps and never lands on a day that was not sent.
    nonisolated static func steppedIndex(count: Int, current: Int, step: Int) -> Int? {
        let next = current + step
        return (0..<count).contains(next) ? next : nil
    }

    /// Batch I: fixed calendar, locale, zone and format, so one
    /// formatter is behaviour-identical. The Audio Graph descriptor
    /// labels every series day on every render (up to the 90-day
    /// window, and scrubbing re-renders), so this built one
    /// DateFormatter per day per render.
    nonisolated(unsafe) private static let chartDayFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_GB")
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.dateFormat = "d MMM yyyy"
        return formatter
    }()

    /// Series days are UTC dates; labelling them in the local zone
    /// could speak the day before.
    nonisolated static func chartDayLabel(_ day: Date) -> String {
        chartDayFormatter.string(from: day)
    }

    nonisolated static func trendLabel(_ change: Double) -> String {
        let percent = Int((change * 100).rounded())
        if percent == 0 { return "Flat versus the first half of the period" }
        return "\(percent > 0 ? "Up" : "Down") \(abs(percent))% versus the first half of the period"
    }

    @ViewBuilder
    private func topPosts(_ insights: CreatorInsightsResponse) -> some View {
        SettingsGroup(title: "Top posts") {
            if insights.topPosts.isEmpty {
                Text("Posts you share in this period appear here, ranked by interactions.")
                    .font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.vertical, 10)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(insights.topPosts.enumerated()), id: \.element.id) { index, post in
                        Button {
                            app.navigation.open(.post(post.postId, .root))
                        } label: {
                            HStack(alignment: .top, spacing: ModulaSpacing.sm) {
                                Text("\(index + 1)").font(.headline.monospacedDigit()).foregroundStyle(palette.secondary).frame(width: 20)
                                VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
                                    Text(post.excerpt.isEmpty ? "Media post" : post.excerpt).font(.subheadline).lineLimit(2).foregroundStyle(palette.primary)
                                    Text("\(post.interactions.formatted()) interactions · \((post.likes + post.reactions).formatted()) likes · \(post.replies.formatted()) replies")
                                        .font(.caption).foregroundStyle(palette.secondary)
                                }
                                Spacer(minLength: 0)
                                Image(systemName: "chevron.right")
                                    .font(.footnote.weight(.semibold))
                                    .foregroundStyle(palette.tertiary)
                                    .accessibilityHidden(true)
                            }
                            .padding(.vertical, ModulaSpacing.xs)
                            .frame(minHeight: 52)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if index < insights.topPosts.count - 1 { Divider() }
                    }
                }
            }
        }
    }

    private func load() async {
        guard app.auth.isSignedIn else { error = "Sign in to see insights."; return }
        let requested = window
        do {
            let value = try await app.client.authenticatedJSON("GET", path: "/v1/creator/insights?days=\(requested)")
            // A slower earlier period must never land over the chosen one.
            guard requested == window else { return }
            let decoded = try GreenfieldValueDecoder.decode(CreatorInsightsResponse.self, from: value)
            // Accepted data replaces the records a selection pointed
            // into, so clear it here too -- a new period or a refresh
            // must never reopen the inspector on a day never picked.
            selectedRawDay = nil
            insights = decoded
            if !availableMetrics(decoded).contains(metric) { metric = .engagement }
            loadedWindow = requested
            error = nil
        } catch {
            guard requested == window else { return }
            if loadedWindow != requested {
                // Nothing honest to show for this period: say so, with a
                // way back, instead of the last period under a new label.
                insights = nil
                loadedWindow = nil
                self.error = "Couldn’t load insights for this period."
            }
        }
    }
}

// MARK: - Payouts ledger (`/v1/creator/payouts`)

struct PayoutsLedgerView: View {
    @Environment(AppEnvironment.self) private var app
    @State private var ledger: PayoutsLedgerResponse?
    @State private var error: String?

    var body: some View {
        SettingsScrollCanvas {
            SettingsHeroBanner(title: "Payouts", subtitle: "Your earnings ledger. Every amount comes from a recorded entry.", symbol: "banknote")
            if let ledger {
                SettingsGroup(title: "Balance") {
                    if ledger.balances.isEmpty {
                        // No balance rows means no earnings — not a
                        // zero in a currency the server never named.
                        Text("No earnings recorded.")
                            .font(.subheadline).foregroundStyle(.secondary)
                            .padding(.vertical, 10)
                    } else {
                        ForEach(ledger.balances) { balance in
                            LabeledContent(balance.currency, value: SettingsMoney.format(minor: balance.amountMinor, currency: balance.currency))
                        }
                    }
                }
                SettingsGroup(title: "Payout method") {
                    Label(ledger.provider == nil ? "Not connected" : "Connected", systemImage: ledger.payoutsEnabled ? "checkmark.seal" : "xmark.seal")
                        .foregroundStyle(ledger.payoutsEnabled ? .primary : .secondary)
                    if let reason = ledger.reason { Text(reason).font(.caption).foregroundStyle(.secondary) }
                }
                SettingsGroup(title: "Activity") {
                    if ledger.entries.isEmpty {
                        Text("Nothing yet. Earnings, fees and payouts will be listed here as they happen.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    } else {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(ledger.entries) { entry in
                                HStack {
                                    VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                                        Text(entry.description).font(.subheadline)
                                        Text(SettingsISODate.parse(entry.occurredAt)?.formatted(date: .abbreviated, time: .omitted) ?? "")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text(SettingsMoney.format(minor: entry.amountMinor, currency: entry.currency))
                                        .font(.subheadline.monospacedDigit())
                                        .foregroundStyle(entry.amountMinor < 0 ? Color.secondary : Color.primary)
                                }
                                .padding(.vertical, ModulaSpacing.xs)
                                .accessibilityElement(children: .combine)
                            }
                        }
                    }
                }
            } else if let error {
                ModulaNotice(tone: .error, message: error, actionTitle: app.auth.isSignedIn ? "Try Again" : nil, action: app.auth.isSignedIn ? { Task { await load() } } : nil)
            } else {
                ModulaSkeletonCards(cards: 2, height: 88)
                    .frame(maxWidth: .infinity, minHeight: 200, alignment: .top)
                    .accessibilityLabel("Loading payouts")
            }
        }
        .navigationTitle("Payouts")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .modulaRefreshable { await load() }
    }

    private func load() async {
        guard app.auth.isSignedIn else { error = "Sign in to see payouts."; return }
        do {
            let value = try await app.client.authenticatedJSON("GET", path: "/v1/creator/payouts")
            ledger = try GreenfieldValueDecoder.decode(PayoutsLedgerResponse.self, from: value)
            error = nil
        } catch {
            self.error = "Couldn’t load your ledger."
        }
    }
}

// MARK: - Invoices (`/v1/commerce/invoices`)

struct InvoicesListView: View {
    @Environment(AppEnvironment.self) private var app
    @State private var invoices: InvoicesResponse?
    @State private var error: String?

    var body: some View {
        SettingsScrollCanvas {
            SettingsGroup(title: "") {
                SettingsToggleCard {
                    if let invoices {
                                    if invoices.items.isEmpty {
                                        ModulaEmptyState(title: "No invoices", message: "You haven’t been charged for anything on Modula. Invoices appear here if you ever are.", symbol: "doc.text")
                                            
                                    } else {
                                        ForEach(invoices.items) { invoice in
                                            HStack {
                                                VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                                                    Text(invoice.description).font(.subheadline.weight(.medium))
                                                    Text("\(invoice.number) · \(SettingsISODate.parse(invoice.issuedAt)?.formatted(date: .abbreviated, time: .omitted) ?? "")")
                                                        .font(.caption).foregroundStyle(.secondary)
                                                }
                                                Spacer()
                                                VStack(alignment: .trailing, spacing: ModulaSpacing.hairline) {
                                                    Text(SettingsMoney.format(minor: invoice.totalMinor, currency: invoice.currency)).font(.subheadline.monospacedDigit())
                                                    Text(invoice.state.capitalized).font(.caption2).foregroundStyle(.secondary)
                                                }
                                            }
                                            .accessibilityElement(children: .combine)
                                        }
                                    }
                                } else if let error {
                                    ModulaNotice(tone: .error, message: error, actionTitle: app.auth.isSignedIn ? "Try Again" : nil, action: app.auth.isSignedIn ? { Task { await load() } } : nil)
                                } else {
                                    ModulaSkeletonCards(cards: 2, height: 64)
                                        .accessibilityLabel("Loading invoices")
                                }
                }
            }
        }
        .navigationTitle("Invoices")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .modulaRefreshable { await load() }
    }

    private func load() async {
        guard app.auth.isSignedIn else { error = "Sign in to see invoices."; return }
        do {
            let value = try await app.client.authenticatedJSON("GET", path: "/v1/commerce/invoices")
            invoices = try GreenfieldValueDecoder.decode(InvoicesResponse.self, from: value)
            error = nil
        } catch {
            self.error = "Couldn’t load invoices."
        }
    }
}

// MARK: - Audio Graph (find 562)

/// VoiceOver can hear this chart and scrub to a day's value. Discrete,
/// because these are daily counts: nothing is interpolated between
/// days, a day the server did not send is absent rather than zero, and
/// the summary is the same total and busiest day shown on screen.
/// Device VoiceOver proof is still owed before this is claimed working.
struct CreatorInsightsChartDescriptor: AXChartDescriptorRepresentable {
    let metric: String
    let days: [(String, Int)]
    let total: Int
    let peak: Int
    let window: Int

    func makeChartDescriptor() -> AXChartDescriptor {
        let top = Double(max(peak, 1))
        return AXChartDescriptor(
            title: "\(metric) per day",
            summary: "Total \(total.formatted()) over \(window) days. Busiest day \(peak.formatted()).",
            xAxis: AXCategoricalDataAxisDescriptor(title: "Day", categoryOrder: days.map(\.0)),
            yAxis: AXNumericDataAxisDescriptor(
                title: metric, range: 0...top,
                gridlinePositions: Array(Set([0, top / 2, top])).sorted(),
                valueDescriptionProvider: { Int($0.rounded()).formatted() }),
            series: [AXDataSeriesDescriptor(
                name: metric, isContinuous: false,
                dataPoints: days.map { AXDataPoint(x: $0.0, y: Double($0.1)) })])
    }

    func updateChartDescriptor(_ descriptor: AXChartDescriptor) {
        let fresh = makeChartDescriptor()
        descriptor.title = fresh.title
        descriptor.summary = fresh.summary
        descriptor.xAxis = fresh.xAxis
        descriptor.yAxis = fresh.yAxis
        descriptor.series = fresh.series
    }
}
