import SwiftUI

// MARK: - Creator dashboard (P2)
//
// The creator's home for monetisation: status, balances, tiers and
// subscribers. Reached from Settings → Monetisation → Creator dashboard,
// and from your own profile. Tiers are fixed server config, so the tiers
// section is read-only: there is no create, edit or pause. Earnings detail
// lives in the payouts ledger (`GET /v1/creator/payouts`); this view links
// there instead of duplicating it. When the P2 routes are not live yet the
// view says so plainly.

struct CreatorDashboardView: View {
    @Environment(AppEnvironment.self) private var app
    @State private var status: MonetisationStatus?
    @State private var subscribers: [CreatorSubscription]?
    @State private var mySubscriptions: [CreatorSubscription]?
    @State private var error: String?
    @State private var notLive = false
    @State private var isEnabling = false
    @State private var cancellingSubscription: CreatorSubscription?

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
            } else if let status {
                dashboardContent(status)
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

    private func dashboardContent(_ status: MonetisationStatus) -> some View {
        Group {
            SettingsHeroBanner(
                title: "Creator dashboard",
                subtitle: "Subscriptions, tips and gifts in one place.",
                symbol: "heart.circle"
            )
            statusSection(status)
            balancesSection(status)
            tiersSection(status)
            subscribersSection
            supportingSection(status)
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

    private func statusSection(_ status: MonetisationStatus) -> some View {
        SettingsGroup(title: "Creator monetisation") {
            VStack(alignment: .leading, spacing: 8) {
                if status.creatorEnabled {
                    Label("Monetisation is on", systemImage: "checkmark.seal.fill")
                        .font(.subheadline.weight(.semibold))
                    if status.providerConfigured {
                        Text("Payments are handled by \(status.provider). Fans can subscribe, tip and send gifts.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("No payment provider is connected yet, so nothing can be earned or paid out.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    if !status.payoutsEnabled, let reason = status.payoutsReason {
                        Text(reason)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    if status.providerConfigured {
                        Text("You keep \(Int(status.creatorShare * 100))% of subscriptions and gifts. Tips are yours in full.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Label("Monetisation is off", systemImage: "heart.slash")
                        .font(.subheadline.weight(.semibold))
                    Text(status.providerConfigured
                         ? "Turn it on so fans can subscribe, tip and send gifts. You keep \(Int(status.creatorShare * 100))% of subscriptions and gifts; tips are yours in full."
                         : "No payment provider is connected yet, so nothing can be sold, earned or paid out. Turning monetisation on now only saves your choice for when one is.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Button {
                        Task { await enable() }
                    } label: {
                        if isEnabling {
                            ProgressView().tint(Color.modulaOnPrimary)
                        } else {
                            Text("Turn on creator monetisation")
                        }
                    }
                    .modulaPrimaryCTA()
                    .disabled(isEnabling)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("monetisation.enable")
                }
            }
        }
    }

    private func balancesSection(_ status: MonetisationStatus) -> some View {
        SettingsGroup(title: "Balance") {
            if status.balances.isEmpty {
                Text("No balance yet. Earnings will show here as they settle.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(status.balances, id: \.currency) { balance in
                        HStack {
                            Text(balance.formattedAmount)
                                .font(.title3.weight(.semibold).monospacedDigit())
                            Spacer()
                            Text("Withdrawable")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Text("Payouts need at least \(SettingsMoney.format(minor: status.payoutThresholdMinor, currency: status.currency)) in the balance.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private func tiersSection(_ status: MonetisationStatus) -> some View {
        // Priced tiers with no provider behind them are a shop window with
        // no shop: nobody can pay them. They appear when payments can.
        if status.providerConfigured {
        SettingsGroup(title: "Subscription tiers", subtitle: "Tiers are set by Modula. Fans pay monthly for a tier.") {
            if status.tiers.isEmpty {
                Text("No tiers are available right now.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(status.tiers.enumerated()), id: \.element.id) { index, tier in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(tier.name).font(.subheadline.weight(.medium))
                                Spacer()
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

    @ViewBuilder
    private var subscribersSection: some View {
        SettingsGroup(title: "Subscribers") {
            if let subscribers {
                let live = subscribers.filter(\.isLive)
                if live.isEmpty {
                    Text("No subscribers yet. When someone subscribes, they'll show up here.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    VStack(alignment: .leading, spacing: 0) {
                        Text("\(live.count) subscriber\(live.count == 1 ? "" : "s") · \(live.filter { $0.status == "active" }.count) active")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .padding(.bottom, ModulaSpacing.xs)
                        ForEach(Array(live.prefix(20).enumerated()), id: \.element.id) { index, subscriber in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("@\(subscriber.fanHandle ?? "unknown")").font(.subheadline.weight(.medium))
                                    Text(tierName(for: subscriber.tierId) ?? subscriber.tierId)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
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
            } else {
                ProgressView().frame(maxWidth: .infinity)
            }
        }
    }

    @ViewBuilder
    private func supportingSection(_ status: MonetisationStatus) -> some View {
        if let mySubscriptions {
            let live = mySubscriptions.filter(\.isLive)
            if !live.isEmpty {
                SettingsGroup(title: "Supporting") {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(live.enumerated()), id: \.element.id) { index, subscription in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("@\(subscription.creatorHandle ?? "unknown")").font(.subheadline.weight(.medium))
                                    Text(supportingSubtitle(for: subscription, status: status))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Button("Cancel", role: .destructive) {
                                    cancellingSubscription = subscription
                                }
                                .font(.subheadline)
                            }
                            .padding(.vertical, ModulaSpacing.xs)
                            if index < live.count - 1 { Divider() }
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

    private func load() async {
        guard app.auth.isSignedIn else {
            error = "Sign in to see your creator dashboard."
            return
        }
        do {
            async let statusValue = service.status()
            async let subscribersValue = service.subscribers()
            async let mineValue = service.mySubscriptions()
            let loaded = try await (statusValue, subscribersValue, mineValue)
            status = loaded.0
            subscribers = loaded.1
            mySubscriptions = loaded.2
            error = nil
            notLive = false
        } catch {
            if MonetisationAvailability.isNotLive(error) {
                notLive = true
                self.error = nil
            } else if status == nil {
                self.error = "Couldn't load the dashboard. Pull to try again."
            }
        }
    }

    private func enable() async {
        guard !isEnabling else { return }
        isEnabling = true
        do {
            _ = try await service.enableCreator()
            app.navigation.flash("Creator monetisation is on", symbol: "checkmark")
            await load()
        } catch {
            app.navigation.flash("Couldn't turn it on. Try again.", symbol: "exclamationmark.triangle")
        }
        isEnabling = false
    }

    private func cancelSupporting(_ subscription: CreatorSubscription) async {
        cancellingSubscription = nil
        do {
            _ = try await service.cancelSubscription(subscriptionId: subscription.subscriptionId)
            app.navigation.flash("Subscription cancelled", symbol: "star.slash")
            await load()
        } catch {
            app.navigation.flash("Couldn't cancel. Try again.", symbol: "exclamationmark.triangle")
        }
    }
}
