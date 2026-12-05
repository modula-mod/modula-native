import SwiftUI

// MARK: - Creator dashboard (P2)
//
// The creator's home for monetisation: earnings, subscribers, tiers and
// recent activity. Reached from Settings → Monetisation → Creator
// dashboard, and from your own profile. Payouts reuse the existing ledger
// (`GET /v1/creator/payouts`); this view links there instead of duplicating
// it. When the P2 routes are not live yet the view says so plainly.

struct CreatorDashboardView: View {
    @Environment(AppEnvironment.self) private var app
    @State private var summary: MonetisationSummary?
    @State private var subscribers: [CreatorSubscriber]?
    @State private var mySubscriptions: [MySubscription]?
    @State private var error: String?
    @State private var notLive = false
    @State private var tierDraft: TierDraft?
    @State private var cancellingHandle: String?

    private var service: MonetisationService { MonetisationService(client: app.client) }

    var body: some View {
        SettingsScrollCanvas {
            if notLive {
                SettingsHeroBanner(
                    title: "Creator dashboard",
                    subtitle: "Subscriptions, tips and gifts in one place.",
                    symbol: "heart.circle"
                )
                ModulaEmptyState(
                    title: "Creator monetisation isn't live yet",
                    message: "Subscriptions, tips and gifts arrive with the creator monetisation release. Your payouts ledger is still available below.",
                    symbol: "heart.circle"
                )
                payoutsLink
            } else if let summary {
                dashboardContent(summary)
            } else if let error {
                ModulaEmptyState(title: "Dashboard unavailable", message: error, symbol: "chart.xyaxis.line")
                payoutsLink
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 240)
            }
        }
        .navigationTitle("Creator dashboard")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
        .sheet(item: $tierDraft) { draft in
            ModulaSheet(sizing: .form) {
                TierEditorSheet(draft: draft, currency: summary?.currency ?? "GBP") {
                    tierDraft = nil
                    Task { await load() }
                }
            }
            .modulaSheetStyle()
        }
        .confirmationDialog(
            "Cancel this subscription?",
            isPresented: Binding(
                get: { cancellingHandle != nil },
                set: { if !$0 { cancellingHandle = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Cancel subscription", role: .destructive) {
                if let handle = cancellingHandle {
                    Task { await cancelSupporting(handle: handle) }
                }
            }
            Button("Keep it", role: .cancel) {}
        } message: {
            Text("You'll keep access until the end of the paid month.")
        }
    }

    private var payoutsLink: some View {
        SettingsGroup(title: "Payouts") {
            SettingsNavigationRow(title: "Payouts", subtitle: "Creator balance", symbol: "banknote") {
                app.navigation.open(.settings(.monetisation(.payouts)))
            }
        }
    }

    private func dashboardContent(_ summary: MonetisationSummary) -> some View {
        Group {
            SettingsHeroBanner(
                title: "Creator dashboard",
                subtitle: "Subscriptions, tips and gifts in one place.",
                symbol: "heart.circle"
            )
            summarySection(summary)
            tiersSection(summary)
            subscribersSection
            recentSection(summary)
            supportingSection
            SettingsGroup(title: "Money out") {
                VStack(spacing: 0) {
                    SettingsNavigationRow(title: "Payouts", subtitle: "Creator balance", symbol: "banknote") {
                        app.navigation.open(.settings(.monetisation(.payouts)))
                    }
                    SettingsDivider()
                    SettingsNavigationRow(title: "Insights", subtitle: "Engagement and followers", symbol: "chart.line.uptrend.xyaxis") {
                        app.navigation.open(.settings(.creator(.insights)))
                    }
                }
            }
            SettingsAPIFootnote(text: "Earnings are recorded in the creator ledger as they happen. Payouts follow the schedule set on the server.")
        }
    }

    private func summarySection(_ summary: MonetisationSummary) -> some View {
        SettingsGroup(title: "Earnings") {
            VStack(alignment: .leading, spacing: 6) {
                Text(summary.formattedNet)
                    .font(.largeTitle.weight(.semibold).monospacedDigit())
                Text("Net earnings · \(SettingsMoney.format(minor: summary.grossMinor, currency: summary.currency)) gross")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            LazyVGrid(columns: ModulaGrid.columns(2, spacing: ModulaSpacing.gutter), spacing: ModulaSpacing.gutter) {
                SettingsStatChip(label: "Subscribers", value: summary.subscriberCount.formatted(), symbol: "person.2")
                SettingsStatChip(label: "Subscriptions", value: SettingsMoney.format(minor: summary.subscriptionEarningsMinor, currency: summary.currency), symbol: "star")
                SettingsStatChip(label: "Tips", value: SettingsMoney.format(minor: summary.tipEarningsMinor, currency: summary.currency), symbol: "heart")
                SettingsStatChip(label: "Gifts", value: SettingsMoney.format(minor: summary.giftEarningsMinor, currency: summary.currency), symbol: "gift")
                SettingsStatChip(label: "Payout balance", value: summary.formattedPayoutBalance, symbol: "banknote")
                SettingsStatChip(label: "Active subscriptions", value: summary.activeSubscriptionCount.formatted(), symbol: "checkmark.seal")
            }
            .padding(.top, ModulaSpacing.xs)
        }
    }

    private func tiersSection(_ summary: MonetisationSummary) -> some View {
        SettingsGroup(title: "Subscription tiers", subtitle: "Fans pay monthly for a tier. Prices run $0.99–$99.99 a month.") {
            if summary.tiers.isEmpty {
                Text("No tiers yet. Create one and fans can subscribe from your profile.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(summary.tiers.enumerated()), id: \.element.id) { index, tier in
                        Button {
                            tierDraft = TierDraft(editing: tier, currency: summary.currency)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(tier.name).font(.subheadline.weight(.medium))
                                    Text("\(tier.formattedPrice) a month\(tier.isActive ? "" : " · paused")")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if let count = tier.subscriberCount {
                                    Text("\(count) subscriber\(count == 1 ? "" : "s")")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Image(systemName: "chevron.right")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, ModulaSpacing.xs)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if index < summary.tiers.count - 1 { Divider() }
                    }
                }
            }
            Button {
                tierDraft = TierDraft(currency: summary.currency)
            } label: {
                Label("Create a tier", systemImage: "plus")
                    .font(.subheadline.weight(.semibold))
            }
            .padding(.top, ModulaSpacing.xs)
            .accessibilityIdentifier("monetisation.tier.create")
        }
    }

    @ViewBuilder
    private var subscribersSection: some View {
        SettingsGroup(title: "Subscribers") {
            if let subscribers {
                if subscribers.isEmpty {
                    Text("No subscribers yet. When someone subscribes, they'll show up here.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(subscribers.prefix(20).enumerated()), id: \.element.id) { index, subscriber in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(subscriber.displayName).font(.subheadline.weight(.medium))
                                    Text("@\(subscriber.handle) · \(subscriber.tierName)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if let since = SettingsISODate.parse(subscriber.since) {
                                    Text("since \(since.formatted(date: .abbreviated, time: .omitted))")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.vertical, ModulaSpacing.xs)
                            if index < min(subscribers.count, 20) - 1 { Divider() }
                        }
                    }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
    }

    private func recentSection(_ summary: MonetisationSummary) -> some View {
        SettingsGroup(title: "Recent activity") {
            if summary.recent.isEmpty {
                Text("Nothing yet. Subscriptions, tips and gifts will be listed here as they happen.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(summary.recent.prefix(20).enumerated()), id: \.element.id) { index, event in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(event.description).font(.subheadline)
                                Text(SettingsISODate.parse(event.occurredAt)?.formatted(date: .abbreviated, time: .omitted) ?? "")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text(event.formattedAmount)
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(event.amountMinor < 0 ? Color.secondary : Color.primary)
                        }
                        .padding(.vertical, ModulaSpacing.xs)
                        .accessibilityElement(children: .combine)
                        if index < min(summary.recent.count, 20) - 1 { Divider() }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var supportingSection: some View {
        if let mySubscriptions, !mySubscriptions.isEmpty {
            SettingsGroup(title: "Supporting") {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(mySubscriptions.enumerated()), id: \.element.id) { index, subscription in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(subscription.creatorDisplayName).font(.subheadline.weight(.medium))
                                Text("\(subscription.tierName) · \(subscription.formattedPrice) a month")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Cancel", role: .destructive) {
                                cancellingHandle = subscription.creatorHandle
                            }
                            .font(.subheadline)
                        }
                        .padding(.vertical, ModulaSpacing.xs)
                        if index < mySubscriptions.count - 1 { Divider() }
                    }
                }
            }
        }
    }

    private func load() async {
        guard app.auth.isSignedIn else {
            error = "Sign in to see your creator dashboard."
            return
        }
        do {
            async let summaryValue = service.dashboard()
            async let subscribersValue = service.subscribers()
            async let mineValue = service.mySubscriptions()
            let loaded = try await (summaryValue, subscribersValue, mineValue)
            summary = loaded.0
            subscribers = loaded.1
            mySubscriptions = loaded.2
            error = nil
            notLive = false
        } catch {
            if MonetisationAvailability.isNotLive(error) {
                notLive = true
                self.error = nil
            } else if summary == nil {
                self.error = "Couldn't load the dashboard. Pull to try again."
            }
        }
    }

    private func cancelSupporting(handle: String) async {
        cancellingHandle = nil
        do {
            try await service.cancelSubscription(handle: handle)
            app.navigation.flash("Subscription cancelled", symbol: "star.slash")
            await load()
        } catch {
            app.navigation.flash("Couldn't cancel. Try again.", symbol: "exclamationmark.triangle")
        }
    }
}

// MARK: - Tier editor

/// Draft for creating or editing a subscription tier. Identifiable so the
/// dashboard can present the editor as a sheet item.
struct TierDraft: Identifiable, Equatable {
    var id: String { editing?.id ?? "new" }
    var editing: CreatorSubscriptionTier?
    var currency: String
    var name: String
    var priceMajor: String
    var description: String
    var perksText: String
    var active: Bool

    init(editing: CreatorSubscriptionTier? = nil, currency: String) {
        self.editing = editing
        self.currency = currency
        name = editing?.name ?? ""
        if let priceMinor = editing?.priceMinor {
            priceMajor = String(format: "%.2f", Double(priceMinor) / 100)
        } else {
            priceMajor = ""
        }
        description = editing?.description ?? ""
        perksText = (editing?.perks ?? []).joined(separator: ", ")
        active = editing?.isActive ?? true
    }

    /// Price in minor units, or nil when the entered price is not a valid
    /// amount in the $0.99-$99.99 band.
    var priceMinor: Int? {
        let cleaned = priceMajor.replacingOccurrences(of: ",", with: ".")
        guard let major = Decimal(string: cleaned), major >= Decimal(99) / 100, major <= Decimal(9999) / 100 else {
            return nil
        }
        var rounded = Decimal()
        var value = major * 100
        NSDecimalRound(&rounded, &value, 0, .plain)
        return (rounded as NSDecimalNumber).intValue
    }

    var perks: [String] {
        perksText
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    var isValid: Bool {
        !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && name.count <= 40
            && priceMinor != nil
    }
}

private struct TierEditorSheet: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State var draft: TierDraft
    let currency: String
    var onSaved: () -> Void = {}

    @State private var isBusy = false
    @State private var error: String?

    private var service: MonetisationService { MonetisationService(client: app.client) }
    private var isEditing: Bool { draft.editing != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(isEditing ? "Edit tier" : "Create a tier")
                .font(.title3.weight(.semibold))
            TextField("Tier name", text: $draft.name)
                .textFieldStyle(.roundedBorder)
            HStack {
                TextField("Price per month", text: $draft.priceMajor)
                    .keyboardType(.decimalPad)
                    .textFieldStyle(.roundedBorder)
                Text(currency)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Text("Between 0.99 and 99.99 a month.")
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField("What subscribers get (optional)", text: $draft.description, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(1...3)
            TextField("Perks, separated by commas (optional)", text: $draft.perksText, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(1...3)
            if isEditing {
                Toggle("Tier active", isOn: $draft.active)
            }
            if let error {
                Text(error).font(.footnote).foregroundStyle(.red)
            }
            Button {
                Task { await save() }
            } label: {
                if isBusy {
                    ProgressView().tint(.white)
                } else {
                    Text(isEditing ? "Save tier" : "Create tier")
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(!draft.isValid || isBusy)
            .frame(maxWidth: .infinity)
            .accessibilityIdentifier("monetisation.tier.save")
        }
        .padding()
    }

    private func save() async {
        guard let priceMinor = draft.priceMinor, !isBusy else { return }
        isBusy = true
        error = nil
        do {
            if let editing = draft.editing {
                _ = try await service.updateTier(
                    tierId: editing.id,
                    name: draft.name.trimmingCharacters(in: .whitespacesAndNewlines),
                    priceMinor: priceMinor,
                    description: draft.description.trimmingCharacters(in: .whitespacesAndNewlines),
                    perks: draft.perks,
                    active: draft.active
                )
                app.navigation.flash("Tier saved", symbol: "checkmark")
            } else {
                _ = try await service.createTier(
                    name: draft.name.trimmingCharacters(in: .whitespacesAndNewlines),
                    priceMinor: priceMinor,
                    currency: currency,
                    description: draft.description.trimmingCharacters(in: .whitespacesAndNewlines),
                    perks: draft.perks
                )
                app.navigation.flash("Tier created", symbol: "checkmark")
            }
            onSaved()
            dismiss()
        } catch {
            if MonetisationAvailability.isNotLive(error) {
                self.error = "Creator monetisation isn't live yet."
            } else {
                self.error = SettingsRemoteError.message(error, fallback: "Couldn't save the tier. Try again.")
            }
        }
        isBusy = false
    }
}
