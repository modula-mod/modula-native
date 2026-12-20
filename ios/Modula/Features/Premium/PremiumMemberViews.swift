import StoreKit
import SwiftUI
import UIKit

// MARK: - Dashboard

struct PremiumDashboardView: View {
    @Environment(AppEnvironment.self) private var app
    @State private var store = PremiumEntitlementStore.shared
    @State private var accountNote: String?

    var body: some View {
        SettingsScrollCanvas {
            PremiumSceneHeader(scene: .unitLake)
            HStack(alignment: .center, spacing: 14) {
                if let asset = PremiumBadgeAsset.profileMark(for: store.plan) {
                    PremiumBadgeImage(asset: asset, size: 72)
                } else {
                    ModulaUnitMark(style: .glass()).frame(width: 72, height: 72)
                }
                VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
                    Text(store.isPreviewing ? "Preview" : "Your plan")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(app.appearance.liveAccent)
                    Text(store.plan.title).font(.title2.weight(.bold))
                    Text(app.premiumPurchases.displayPrice(plan: store.plan, billing: store.selectedBilling)
                         ?? (store.plan.isPaid ? "Managed by Apple" : "Free"))
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            Text(statusLine).font(.subheadline).foregroundStyle(.secondary)

            LazyVGrid(columns: ModulaGrid.columns(2, spacing: ModulaSpacing.gutter), spacing: ModulaSpacing.gutter) {
                dashboardCard("Visitor insights", "Coming soon", "chart.bar") { open(.visitors) }
                dashboardCard("Storage", "\(store.plan.storageGB) GB planned", "internaldrive") { open(.storage) }
                dashboardCard("Premium badge", store.plan.shortTitle, "seal") { open(.badge) }
                dashboardCard("In-Mail", "In Creator tools", "envelope") { open(.creator) }
            }

            VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                Text("\(store.plan.shortTitle) catalogue").font(.headline)
                TelegramSettingsCard {
                    let included = PremiumFeature.allCases.filter { store.plan.includes($0.minimumPlan) }
                    if included.isEmpty {
                        Text("Core already includes today’s Modula. Premium only adds.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .padding(ModulaSpacing.md)
                    } else {
                        ForEach(Array(included.enumerated()), id: \.element.id) { index, feature in
                            HStack(spacing: ModulaSpacing.sm) {
                                Image(systemName: feature.isLiveBenefit ? "checkmark.circle.fill" : "circle.dashed")
                                    .foregroundStyle(.primary)
                                VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                                    Text(feature.title).font(.subheadline.weight(.semibold))
                                    Text(catalogueLine(feature)).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, ModulaSpacing.md)
                            .padding(.vertical, 10)
                            if index < included.count - 1 { TelegramDivider() }
                        }
                    }
                }
            }

            Button { open(.manage) } label: {
                Text("Manage subscription")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Color.modulaOnPrimary)
                    .frame(maxWidth: .infinity, minHeight: 52)
            }
            .buttonStyle(ModulaPressStyle(scale: 0.97))
            .modulaPrimaryCTA()
            .accessibilityIdentifier("premium.dashboard.manage")
            Button("Explore all features") { open(.features) }
                .font(.body.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 44)
            if let accountNote {
                SettingsAPIFootnote(text: accountNote)
            }
            PremiumDisclaimerText()
        }
        .navigationTitle(store.plan.shortTitle)
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("premium.dashboard")
        .task { await refreshAccount() }
    }

    private var statusLine: String {
        if store.isPreviewing { return "Previewing \(store.plan.title) on this device. This is not a purchase." }
        return store.plan.isPaid ? "Server-verified membership." : "You’re on Modula Core — free."
    }

    private func catalogueLine(_ feature: PremiumFeature) -> String {
        switch feature {
        case .inMail:
            return "\(store.plan.inMailCreditsPerMonth) a month in the catalogue. A live allowance is coming soon."
        case .profileVisitors:
            return store.plan.visitorHistoryDays == 0 ? "Not in this plan." : "\(store.plan.visitorHistoryDays)-day range in the catalogue. Coming soon."
        case .unlimitedModules:
            if let slots = store.plan.moduleSlots { return "Up to \(slots) modules in the catalogue." }
            return "No module cap in the catalogue."
        default:
            return feature.availability
        }
    }

    private func dashboardCard(_ title: String, _ detail: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                Image(systemName: symbol).foregroundStyle(.primary)
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                Text(detail).font(.caption).foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
            .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous), interactive: true)
        }
        .buttonStyle(.plain)
    }

    private func open(_ route: PremiumSettingsRoute) {
        app.navigation.open(.settings(.premium(route)))
    }

    private func refreshAccount() async {
        guard app.auth.isSignedIn else {
            accountNote = "Sign in to load membership. The plan above is on this device."
            return
        }
        var notes: [String] = []
        do {
            let membership = try await PremiumRemote.loadMembership(client: app.client)
            store.apply(membership)
            notes.append("Membership revision \(membership.revision) loaded from GreenField.")
        } catch {
            notes.append("Membership couldn’t be refreshed.")
        }
        do {
            try await PremiumRemote.loadEntitlements(client: app.client)
        } catch {
            notes.append("Entitlements couldn’t be refreshed.")
        }
        accountNote = notes.joined(separator: " ")
    }
}

// MARK: - Choose features

struct PremiumFeaturesView: View {
    @Environment(AppEnvironment.self) private var app
    @State private var store = PremiumEntitlementStore.shared

    var body: some View {
        SettingsScrollCanvas {
            PremiumMasthead(
                eyebrow: store.selectedPlan.shortTitle.uppercased(),
                title: "Plan catalogue",
                subtitle: "Live and planned pieces for \(store.selectedPlan.title), named separately. Nothing here turns a feature on."
            )
            ModulaSegmentedControl("Plan", selection: $store.selectedPlan, options: PremiumPlan.allCases) { $0.shortTitle }
            .accessibilityIdentifier("premium.features.plan")
            TelegramSettingsCard {
                ForEach(Array(PremiumFeature.allCases.enumerated()), id: \.element.id) { index, feature in
                    let included = store.selectedPlan.includes(feature.minimumPlan)
                    HStack(spacing: ModulaSpacing.sm) {
                        Image(systemName: included && feature.isLiveBenefit ? "checkmark.circle.fill" : (included ? "circle.dashed" : "circle"))
                            .foregroundStyle(included ? app.appearance.liveAccent : Color.secondary)
                        VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                            Text(feature.title).font(.subheadline.weight(.semibold))
                            Text(included ? feature.availability : "Planned from \(feature.minimumPlan.shortTitle) · \(feature.availability)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, ModulaSpacing.md)
                    .padding(.vertical, 10)
                    .accessibilityElement(children: .combine)
                    if index < PremiumFeature.allCases.count - 1 { TelegramDivider() }
                }
            }
            Text("Limits in the plan catalogue are not live usage.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            PremiumDisclaimerText()
        }
        .navigationTitle("Plan catalogue")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("premium.features")
    }
}

// MARK: - Manage

struct PremiumManageView: View {
    @Environment(AppEnvironment.self) private var app
    @State private var store = PremiumEntitlementStore.shared
    @State private var confirming = false
    @State private var billingNote = "Apple manages your subscription, including its payment method."

    var body: some View {
        SettingsScrollCanvas {
            PremiumSceneHeader(scene: .sunrise)
            ModulaPageTitle(title: "Manage subscription")
            VStack(alignment: .leading, spacing: 6) {
                Text("Your plan").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Text(store.plan.title).font(.title3.weight(.semibold))
                Text(app.premiumPurchases.displayPrice(plan: store.plan, billing: store.selectedBilling)
                     ?? (store.plan.isPaid ? "Managed by Apple" : "Free"))
                    .font(.subheadline.monospacedDigit())
                Text(store.isPreviewing ? "Debug preview — not a membership" : (store.plan.isPaid ? "Confirmed by GreenField" : "No paid plan"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(app.appearance.liveAccent)
            }
            .padding(ModulaSpacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous), interactive: false, specular: true)

            TelegramSettingsCard {
                periodRow
                TelegramDivider()
                manageRow("Payment method", store.plan.isPaid ? "Managed by Apple" : "No paid plan", "creditcard") {
                    Task { await openAppleSubscriptions() }
                }
                .disabled(!store.plan.isPaid || store.isPreviewing)
                TelegramDivider()
                manageRow("Change plan", "Compare plans", "arrow.left.arrow.right") {
                    app.navigation.open(.settings(.premium(.compare)))
                }
                TelegramDivider()
                manageRow("Billing and invoices", "From your account", "doc.text") {
                    app.navigation.open(.settings(.monetisation(.invoices)))
                }
                TelegramDivider()
                manageRow("Mark visibility", "On your identity", "seal") {
                    app.navigation.open(.settings(.premium(.badge)))
                }
                TelegramDivider()
                manageRow("Restore purchases", "Ask Apple to sync", "arrow.clockwise") {
                    Task {
                        _ = await app.premiumPurchases.restore()
                        billingNote = app.premiumPurchases.message ?? "Apple purchase sync finished."
                    }
                }
            }
            Text(billingNote).font(.footnote).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 6) {
                Text("What you can do here").font(.subheadline.weight(.semibold))
                Text("Compare shows the planned catalogue. Billing and invoices opens your account records. Mark visibility controls whether a confirmed membership mark shows on your identity.")
                if store.isPreviewing { Text("You're previewing a plan on this device only; nothing has been charged.") }
            }
            .font(.footnote).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)

            if store.plan.isPaid && !store.isPreviewing {
                Button {
                    confirming = true
                } label: {
                    VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                        Text("Cancel subscription").font(.body.weight(.semibold))
                        Text("Nothing you own is deleted.").font(.caption)
                    }
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(ModulaSpacing.md)
                }
                .buttonStyle(.plain)
                .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous), interactive: true, tint: Color.red.opacity(0.2))
                .accessibilityIdentifier("premium.manage.cancel")
            }

            if confirming {
                VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                    Text("If you moved to Core").font(.headline)
                    ForEach(PremiumDowngrade.outcomes(from: store.plan, to: .core, usage: PremiumUsage())) { outcome in
                        VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                            Text(outcome.title).font(.subheadline.weight(.semibold))
                            Text(outcome.detail).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Text("Apple manages cancellation. GreenField keeps your data and updates access only after a verified Apple transaction or server notification.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button("Open Apple subscriptions") {
                        Task { await openAppleSubscriptions() }
                    }
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .accessibilityIdentifier("premium.manage.openApple")
                }
                .accessibilityIdentifier("premium.manage.downgrade")
            }
            PremiumDisclaimerText()
        }
        .navigationTitle("Manage subscription")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("premium.manage")
        .task { await app.premiumPurchases.refreshMembership() }
    }

    /// The current paid period's end, from the server membership record
    /// (`expiresAt`). The server reports renewal as unknown, so this is
    /// never labelled a billing date.
    private var periodRow: some View {
        HStack(spacing: ModulaSpacing.sm) {
            Image(systemName: "calendar").frame(width: 24).foregroundStyle(.primary)
            VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                Text("Current period ends").font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                Text(periodSubtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, ModulaSpacing.md)
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }

    private var periodSubtitle: String {
        if store.isPreviewing { return "Preview on this device — no paid period" }
        guard store.plan.isPaid else { return "No paid plan" }
        guard let expires = store.serverExpiresAt else { return "Not on your membership record" }
        return expires.formatted(date: .abbreviated, time: .omitted)
    }

    private func manageRow(_ title: String, _ subtitle: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: ModulaSpacing.sm) {
                Image(systemName: symbol).frame(width: 24).foregroundStyle(.primary)
                VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                    Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                    Text(subtitle).font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, ModulaSpacing.md)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func openAppleSubscriptions() async {
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else {
            billingNote = "Apple subscription management is unavailable in this window."
            return
        }
        do {
            try await AppStore.showManageSubscriptions(in: scene)
            billingNote = "Apple subscription management closed. GreenField will apply verified changes."
            await app.premiumPurchases.refreshMembership()
        } catch {
            billingNote = "Apple subscription management couldn’t be opened."
        }
    }
}

// MARK: - Studio

struct PremiumStudioView: View {
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        SettingsScrollCanvas {
            PremiumSceneHeader(scene: .studio)
            PremiumBadgeImage(asset: .obsidian, size: 88)
                .frame(maxWidth: .infinity)
            Text("Built for businesses and teams.")
                .font(.largeTitle.weight(.bold))
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
            Text(PremiumDisplayPrice.line(plan: .studio, billing: .monthly, applePrice: app.premiumPurchases.displayPrice(plan: .studio, billing: .monthly)))
                .font(.headline.monospacedDigit())
                .frame(maxWidth: .infinity)
            Text("Give your team more room to connect and create. Seats and roles aren’t available yet.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            TelegramSettingsCard {
                ForEach(Array(Self.rows.enumerated()), id: \.offset) { index, row in
                    HStack {
                        VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                            Text(row).font(.subheadline.weight(.semibold))
                            Text("Coming soon").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                    }
                    .padding(.horizontal, ModulaSpacing.md)
                    .padding(.vertical, 10)
                    if index < Self.rows.count - 1 { TelegramDivider() }
                }
            }
            Button {
                app.navigation.open(.settings(.help(.contact)))
            } label: {
                Text("Contact support")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Color.modulaOnPrimary)
                    .frame(maxWidth: .infinity, minHeight: 52)
            }
            .buttonStyle(ModulaPressStyle(scale: 0.97))
            .modulaPrimaryCTA()
            PremiumDisclaimerText()
        }
        .navigationTitle("Studio")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("premium.studio")
        .task { await app.premiumPurchases.prepare() }
    }

    private static let rows = [
        "Team seats and roles",
        "Shared inbox",
        "Team CRM",
        "Brand customisation",
        "Team analytics",
        "Dedicated support"
    ]
}

// MARK: - Storage

struct PremiumStorageView: View {
    @Environment(AppEnvironment.self) private var app
    @State private var store = PremiumEntitlementStore.shared
    @State private var local: StorageUsageSnapshot?

    private static let rows: [(String, String, String, Color)] = [
        ("Automatic backup", "Your content backed up across devices", "icloud.and.arrow.up.fill", .green),
        ("Access anywhere", "View and manage files on any device", "laptopcomputer.and.iphone", .blue),
        ("Version history", "Go back to earlier versions", "clock.arrow.circlepath", .purple),
        ("Large file support", "Upload and work with large files", "doc.fill", .pink)
    ]

    var body: some View {
        SettingsScrollCanvas {
            ModulaPageTitle(title: "Storage & Files", subtitle: "More room for what matters.", spacing: ModulaSpacing.xxs) {
                Image("SceneStorageCloud").resizable().scaledToFit().frame(width: 120, height: 96).accessibilityHidden(true)
            }

            HStack(spacing: 18) {
                ZStack {
                    Circle().stroke(Color.primary.opacity(0.08), lineWidth: 14)
                    Circle().stroke(app.appearance.liveAccent.opacity(0.35), style: StrokeStyle(lineWidth: 14, dash: [4, 6]))
                    VStack(spacing: 0) {
                        Text("\(store.plan.storageGB) GB").font(.title3.bold().monospacedDigit())
                        Text("allowance").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .frame(width: 120, height: 120)
                .accessibilityElement(children: .combine)
                VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                    Text("Catalogue for \(store.plan.shortTitle)").font(.headline)
                    Text("This is a planned catalogue figure, not a live cloud allowance. Cloud usage isn’t reported, so nothing is guessed.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    if let local {
                        Label("\(ByteCountFormatter.string(fromByteCount: local.totalBytes, countStyle: .file)) on this iPhone", systemImage: "iphone")
                            .font(.caption.weight(.semibold))
                    }
                }
            }
            .padding(ModulaSpacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous), interactive: false, specular: true)
            .accessibilityIdentifier("premium.storage.allowance")

            Text("Need more space?").font(.title3.bold())
            Text("Higher limits are in the planned Horizon and Studio catalogue.").font(.subheadline).foregroundStyle(.secondary)
            VStack(spacing: ModulaSpacing.xs) {
                ForEach(Self.rows, id: \.0) { row in
                    HStack(spacing: ModulaSpacing.sm) {
                        Image(systemName: row.2)
                            .font(.body.weight(.semibold)).foregroundStyle(.white)
                            .frame(width: 40, height: 40)
                            .background(row.3.gradient, in: RoundedRectangle(cornerRadius: ModulaRadius.control, style: .continuous))
                        VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                            Text(row.0).font(.subheadline.weight(.semibold))
                            Text(row.1).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("Coming soon").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    }
                    .padding(ModulaSpacing.sm)
                    .frame(minHeight: 64)
                    .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous), interactive: false)
                    .accessibilityElement(children: .combine)
                }
            }
            Button {
                app.navigation.open(.settings(.premium(.compare)))
            } label: {
                HStack { Text("Explore storage plans"); Spacer(); Image(systemName: "arrow.right") }
                    .font(.body.weight(.semibold))
                    .padding(.horizontal, 20)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .modulaPrimaryCTA()
            SettingsAPIFootnote(text: "There is no storage-usage route, so used cloud space, file lists and backups are not shown.")
        }
        .navigationTitle("Storage & Files")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("premium.storage")
        .task { local = await Task.detached(priority: .utility) { StorageUsageSnapshot.measure() }.value }
    }
}

// MARK: - Visitors

struct PremiumVisitorsView: View {
    @Environment(AppEnvironment.self) private var app
    @State private var insights: CreatorInsightsResponse?
    @State private var error: String?

    var body: some View {
        SettingsScrollCanvas {
            Text("Visitor insights").modulaType(.hero, shrinks: true).frame(maxWidth: .infinity, alignment: .leading)
            Text("Counted activity, without inventing visitors.").modulaType(.callout, color: .secondary)
            VStack(alignment: .leading, spacing: 6) {
                Text("Identity visitors").font(.headline)
                Text("Coming soon").font(.title2.weight(.semibold))
                Text("Identity views aren’t shown. Modula doesn’t estimate them.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .padding(ModulaSpacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous), interactive: false)
            .accessibilityIdentifier("premium.visitors.soon")

            if let insights {
                Text("Activity that is counted").font(.headline)
                LazyVGrid(columns: ModulaGrid.columns(2, spacing: ModulaSpacing.gutter), spacing: ModulaSpacing.gutter) {
                    SettingsStatChip(label: "Followers", value: insights.totals.followers.formatted(), symbol: "person.2")
                    SettingsStatChip(label: "New followers", value: insights.totals.newFollowers.formatted(), symbol: "person.badge.plus")
                    SettingsStatChip(label: "Likes & reactions", value: (insights.totals.likes + insights.totals.reactions).formatted(), symbol: "heart")
                    SettingsStatChip(label: "Comments", value: insights.totals.comments.formatted(), symbol: "bubble.left")
                }
                SettingsAPIFootnote(text: "From your posts and identity, excluding your own. Not tracked: \(CreatorInsightsView.untrackedLabel(insights.notTracked)).")
            } else if let error {
                ModulaNotice(
                    tone: .error,
                    message: error,
                    actionTitle: "Try Again",
                    action: { Task { await load() } }
                )
            } else if app.auth.isSignedIn {
                ModulaSkeletonCards(cards: 2)
            } else {
                ModulaEmptyState(
                    title: "Sign in for insights",
                    message: "Sign in to load counted activity.",
                    symbol: "person.crop.circle",
                    primaryTitle: "Sign In",
                    primaryAction: { app.navigation.open(.auth(.login)) },
                    fillsHeight: false
                )
            }
            Button("Open insights") { app.navigation.open(.settings(.creator(.insights))) }
                .buttonStyle(.modulaPrimary)
                .frame(maxWidth: 280)
        }
        .navigationTitle("Visitor insights")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("premium.visitors")
        .task { await load() }
    }

    private func load() async {
        guard app.auth.isSignedIn else { return }
        do {
            insights = try await PremiumRemote.loadInsights(client: app.client)
            error = nil
        } catch {
            if insights == nil { self.error = "Counted activity couldn’t be loaded. Identity visitors stay coming soon." }
        }
    }
}

// MARK: - Creator tools

struct PremiumCreatorView: View {
    @Environment(AppEnvironment.self) private var app
    @State private var moneyStatus: MonetisationStatus?
    @State private var moneyFetchedAt: Date?
    // Money follows MoneyGate here too: no payouts row for a normal user
    // until tips are real, and subscriptions are not v1 at all.
    private var moneyLive: Bool {
        MoneyGate.ownPanel(status: moneyStatus, fetchedAt: moneyFetchedAt,
                           developerMode: SettingsEligibility.currentDeveloperMode) == .live
    }

    var body: some View {
        SettingsScrollCanvas {
            PremiumMasthead(
                eyebrow: "HORIZON PLUS",
                title: "Creator tools.",
                subtitle: "Create and grow. Tools without a route say coming soon."
            )
            TelegramSettingsCard {
                creatorRow("Scheduled posts", false, .drafts(.root))
                TelegramDivider()
                creatorRow("Storefront", true, nil)
                TelegramDivider()
                creatorRow("Advanced analytics", false, .settings(.creator(.insights)))
                if moneyLive {
                    TelegramDivider()
                    creatorRow("Payouts", false, .settings(.monetisation(.payouts)))
                }
                TelegramDivider()
                creatorRow("In-Mail", false, .messages(.inMail(.inbox)))
                TelegramDivider()
                creatorRow("Custom links", true, nil)
                TelegramDivider()
                creatorRow("Priority support", true, nil)
                TelegramDivider()
                creatorRow("Content planning", true, nil)
            }
            PremiumDisclaimerText()
        }
        .navigationTitle("Creator tools")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("premium.creator")
        .task(id: moneyIdentityKey(app)) {
            moneyStatus = nil; moneyFetchedAt = nil
            (moneyStatus, moneyFetchedAt) = await loadMoneyStatus(app)
        }
    }

    private func creatorRow(_ title: String, _ soon: Bool, _ route: AppRoute?) -> some View {
        Button {
            if let route { app.navigation.open(route) }
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                    Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                    Text(soon ? "Coming soon" : "Opens the live screen")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if route != nil {
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, ModulaSpacing.md)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(soon)
    }
}

// MARK: - More possibilities

struct PremiumPossibilitiesView: View {
    @Environment(AppEnvironment.self) private var app
    @State private var store = PremiumEntitlementStore.shared

    var body: some View {
        SettingsScrollCanvas {
            PremiumMasthead(
                eyebrow: "PREMIUM",
                title: "More possibilities with modula.",
                subtitle: "More reach. More room. More expression.",
                unit: .premiumGold
            )
            HStack(spacing: 10) {
                possibility(.core)
                possibility(.plus)
                possibility(.horizon)
            }
            Text("Live and planned").font(.headline)
            LazyVGrid(columns: ModulaGrid.columns(2, spacing: ModulaSpacing.gutter), spacing: ModulaSpacing.gutter) {
                SettingsFeatureTile(title: "More storage", detail: "Up to \(PremiumPlan.horizon.storageGB) GB in the Horizon catalogue.", symbol: "internaldrive", tint: app.appearance.liveAccent)
                SettingsFeatureTile(title: "Premium tools", detail: "In-Mail and counted activity are live. Premium limits are planned.", symbol: "sparkles", tint: app.appearance.liveAccent)
                SettingsFeatureTile(title: "Deeper insights", detail: "Counted activity is live. Identity visitors are coming soon.", symbol: "chart.bar", tint: app.appearance.liveAccent)
                SettingsFeatureTile(title: "Priority support", detail: "Coming soon.", symbol: "headphones", tint: app.appearance.liveAccent)
            }
            Button {
                store.selectedPlan = .horizon
                app.navigation.open(.settings(.premium(.purchase)))
            } label: {
                VStack(spacing: ModulaSpacing.hairline) {
                    Text(app.premiumPurchases.displayPrice(plan: .horizon, billing: .monthly) == nil ? "Horizon is not on sale yet" : "Test Horizon in Sandbox")
                    Text(PremiumDisplayPrice.line(plan: .horizon, billing: .monthly, applePrice: app.premiumPurchases.displayPrice(plan: .horizon, billing: .monthly)))
                        .font(.caption)
                }
                .font(.body.weight(.semibold))
                .foregroundStyle(Color.modulaOnPrimary)
                .frame(maxWidth: .infinity, minHeight: 56)
            }
            .buttonStyle(ModulaPressStyle(scale: 0.97))
            .modulaPrimaryCTA()
            .disabled(app.premiumPurchases.displayPrice(plan: .horizon, billing: .monthly) == nil)
            .accessibilityIdentifier("premium.possibilities.horizon")
            PremiumDisclaimerText()
        }
        .navigationTitle("More possibilities")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("premium.possibilities")
        .task { await app.premiumPurchases.prepare() }
    }

    private func possibility(_ plan: PremiumPlan) -> some View {
        let current = store.plan == plan
        return VStack(alignment: .leading, spacing: 6) {
            if plan == .recommended {
                Text("Recommended").font(.caption2.weight(.semibold)).foregroundStyle(app.appearance.liveAccent)
            }
            Text(plan.shortTitle).font(.headline)
            Text(PremiumDisplayPrice.line(plan: plan, billing: .monthly, applePrice: app.premiumPurchases.displayPrice(plan: plan, billing: .monthly)))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            Text(plan.tagline).font(.caption2).foregroundStyle(.secondary).lineLimit(3)
            Spacer(minLength: 0)
            Button(current ? "Current plan" : (plan == .core ? "Core" : "View")) {
                store.selectedPlan = plan
                app.navigation.open(.settings(.premium(.compare)))
            }
            .font(.caption.weight(.semibold))
            .disabled(current && plan == .core)
        }
        .padding(ModulaSpacing.sm)
        .frame(maxWidth: .infinity, minHeight: 180, alignment: .topLeading)
        .modulaGlass(
            in: RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous),
            interactive: false,
            tint: plan == .recommended ? app.appearance.liveAccent.opacity(0.35) : nil,
            specular: plan == .recommended
        )
    }
}

struct PremiumSceneHeader: View {
    var scene: ShellScene

    var body: some View {
        ShellSceneImage(scene: scene)
            .scaledToFill()
            .frame(height: 128)
            .frame(maxWidth: .infinity)
            .clipped()
            .clipShape(RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous))
            .accessibilityHidden(true)
    }
}
