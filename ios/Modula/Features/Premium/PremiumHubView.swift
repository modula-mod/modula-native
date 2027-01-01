import SwiftUI
import UIKit

// MARK: - Modula Premium hub (phase 1, UI only)
//
// Settings → Modula Premium, and "What's in Horizon" from a premium mark's popover.
// Psychology (see the plan page): few clearly ordered plans with one labelled recommendation
// (Hick–Hyman; choice overload treated as conditional), honest price framing (annual total next to
// the per-month figure), and no urgency, scarcity or guilt copy anywhere.

extension PremiumPlan {
    /// Accent used for plan chrome (cards, pills). Badge marks themselves come from the identity marks.
    var tint: Color {
        switch self {
        case .core: Color.secondary
        case .plus: Color(red: 0.55, green: 0.59, blue: 0.65)
        case .horizon: Color(red: 0.886, green: 0.71, blue: 0.29)
        case .horizonPlus: Color(red: 0.93, green: 0.54, blue: 0.42)
        case .studio: Color(red: 0.36, green: 0.34, blue: 0.40)
        }
    }

    var gradient: LinearGradient {
        switch self {
        case .horizonPlus:
            LinearGradient(colors: [Color(red: 0.96, green: 0.84, blue: 0.48), Color(red: 0.93, green: 0.54, blue: 0.42), Color(red: 0.43, green: 0.34, blue: 0.94)], startPoint: .topLeading, endPoint: .bottomTrailing)
        case .studio:
            LinearGradient(colors: [Color(red: 0.23, green: 0.23, blue: 0.26), Color(red: 0.07, green: 0.07, blue: 0.09)], startPoint: .topLeading, endPoint: .bottomTrailing)
        default:
            LinearGradient(colors: [tint.opacity(0.95), tint.opacity(0.55)], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }

    var symbol: String {
        switch self {
        case .core: "circle.grid.2x2"
        case .plus: "sparkle"
        case .horizon: "sun.horizon.fill"
        case .horizonPlus: "sun.max.fill"
        case .studio: "building.2.fill"
        }
    }
}

struct PremiumHubView: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Speed audit #12: tiers already fetched for this account — see refreshCatalogue().
    private static var tiersLoadedAccountID: String?
    @State private var store = PremiumEntitlementStore.shared
    @State private var audience: PremiumAudience = .personal
    @State private var expandedFAQ: String?
    @State private var catalogueNote: String?

    var body: some View {
        SettingsScrollCanvas {
            // Reference order: promise + Unit stage, billing toggle, side-by-side plans, benefits grid.
            PremiumPromiseMasthead()
            PremiumHeroCard(plan: store.plan, previewing: store.isPreviewing)

            ModulaSegmentedControl("Audience", selection: $audience, options: PremiumAudience.allCases) { $0.title }
            .accessibilityIdentifier("premium.audience")
            .onChange(of: audience) { _, value in
                guard !value.plans.contains(store.selectedPlan) else { return }
                store.selectedPlan = value == .personal ? .recommended : .studio
            }

            HStack {
                PremiumBillingToggle(selection: $store.selectedBilling)
                    .accessibilityIdentifier("premium.billing")
                Spacer(minLength: 8)
                Text("Not on sale")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 10) {
                    ForEach(audience.plans) { plan in
                        PremiumPlanColumn(
                            plan: plan,
                            billing: store.selectedBilling,
                            selected: store.selectedPlan == plan,
                            current: store.plan == plan
                        ) {
                            withAnimation(ModulaMotion.animation(.selection, personality: app.appearance.motion, reduceMotion: reduceMotion)) {
                                store.selectedPlan = plan
                            }
                            HapticEngine.shared.play(.selection)
                        }
                    }
                }
                .padding(.vertical, ModulaSpacing.sm)
            }
            // Audit #10: this rail sits inside the canvas's padded column,
            // so it takes the edge-to-edge variant -- the plain rail let the
            // third tier card draw past the page margin and clip mid-card at
            // the screen edge. First/last cards still align with the inset.
            .modulaEdgeToEdgeRail()
            .accessibilityIdentifier("premium.plans")

            Text(PremiumDisplayPrice.note)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("premium.placeholderNote")

            PremiumWhatYouGetGrid {
                app.navigation.open(.settings(.premium(.compare)))
            }

            TelegramSettingsCard {
                ModulaListRow(title: "Dashboard", symbol: "square.grid.2x2", action: {
                    app.navigation.open(.settings(.premium(.dashboard)))
                }, style: .telegram, value: store.plan.shortTitle, tileTint: app.appearance.liveAccent)
                .accessibilityIdentifier("premium.dashboard.link")
                TelegramDivider()
                ModulaListRow(title: "Compare plans", symbol: "checklist", action: {
                    app.navigation.open(.settings(.premium(.compare)))
                }, style: .telegram, tileTint: app.appearance.liveAccent)
                TelegramDivider()
                ModulaListRow(title: "Why Horizon", symbol: "sun.horizon.fill", action: {
                    app.navigation.open(.settings(.premium(.intro)))
                }, style: .telegram, tileTint: app.appearance.liveAccent)
                .accessibilityIdentifier("premium.intro.link")
                TelegramDivider()
                ModulaListRow(title: "Premium badge", symbol: "seal.fill", action: {
                    app.navigation.open(.settings(.premium(.badge)))
                }, style: .telegram, value: store.plan.showsBadge ? store.plan.shortTitle : "Core", tileTint: app.appearance.liveAccent)
                .accessibilityIdentifier("premium.badge.link")
            }

            faq

            if let catalogueNote {
                SettingsAPIFootnote(text: catalogueNote)
            }
            Text(PremiumCatalog.membershipDisclaimer)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("premium.disclaimer")

            #if DEBUG
            PremiumDeveloperCard(store: store)
            #endif
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            PremiumStickyCTA(plan: store.selectedPlan, billing: store.selectedBilling, currentPlan: store.plan) {
                app.navigation.open(.settings(.premium(.compare)))
            }
        }
        .navigationTitle("modula Premium")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("premium.hub")
        .task { await refreshCatalogue() }
    }

    private func refreshCatalogue() async {
        guard app.auth.isSignedIn else {
            catalogueNote = "Sign in to check membership and any Apple Sandbox product. No catalogue price is shown."
            return
        }
        do {
            // Speed audit #12: tiers are the same for this account until
            // sign-out — don't re-fetch them on every Premium open. A failed
            // fetch leaves the flag unset, so the next open retries.
            let accountID = app.auth.account?.accountId
            if Self.tiersLoadedAccountID != accountID {
                _ = try await PremiumRemote.loadTiers(client: app.client)
                Self.tiersLoadedAccountID = accountID
            }
            await app.premiumPurchases.prepare()
            catalogueNote = app.premiumPurchases.message
                ?? "Apple Sandbox is configured for testing. Apple supplies its price, and Sandbox never charges you."
        } catch {
            catalogueNote = "Couldn’t refresh membership or Apple Sandbox. Planned benefits stay labelled planned."
        }
    }

    private var faq: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            Text("Questions").font(.headline)
            TelegramSettingsCard {
                ForEach(Array(PremiumCatalog.faq.enumerated()), id: \.element.id) { index, item in
                    PremiumFAQRow(item: item, expanded: expandedFAQ == item.id) {
                        withAnimation(ModulaMotion.animation(.reveal, personality: app.appearance.motion, reduceMotion: reduceMotion)) {
                            expandedFAQ = expandedFAQ == item.id ? nil : item.id
                        }
                    }
                    if index < PremiumCatalog.faq.count - 1 {
                        Rectangle().fill(Color(uiColor: .separator)).frame(height: 1 / UIScreen.main.scale).padding(.leading, ModulaSpacing.md)
                    }
                }
            }
        }
        .accessibilityIdentifier("premium.faq")
    }
}

// MARK: Hero

struct PremiumHeroCard: View {
    let plan: PremiumPlan
    let previewing: Bool

    var body: some View {
        // Compact member status. The big visual is the Unit stage in the masthead above, so this
        // card no longer repeats a scene image (one focal point per screen).
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            HStack(spacing: ModulaSpacing.sm) {
                ModulaUnitMark(style: .glass(ModulaBrandPalette.lavenderDeep))
                    .frame(width: ModulaPremiumMetrics.planIconSize, height: ModulaPremiumMetrics.planIconSize)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                    Text("modula Premium").font(.title3.weight(.semibold))
                    Text(statusLine).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            Text(PremiumCatalog.positioning)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(ModulaSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous), interactive: false, tint: ModulaBrandPalette.lavender, specular: true)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("premium.hero")
    }

    private var statusLine: String {
        if previewing { return "Previewing \(plan.shortTitle) · Debug only" }
        return plan.isPaid ? "You’re on \(plan.title)" : "You’re on modula Core — free, forever"
    }
}

// MARK: Plan card

struct PremiumPlanCard: View {
    let plan: PremiumPlan
    let billing: PremiumBilling
    let selected: Bool
    let current: Bool
    var action: () -> Void
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: ModulaSpacing.sm) {
                Image(systemName: plan.symbol)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: ModulaPremiumMetrics.planIconSize, height: ModulaPremiumMetrics.planIconSize)
                    .background(plan.gradient, in: RoundedRectangle(cornerRadius: ModulaRadius.small, style: .continuous))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
                    HStack(spacing: ModulaSpacing.xs) {
                        Text(plan.title).font(.body.weight(.semibold))
                        if plan == .recommended {
                            // Recommendation uses the accent, matching the selected state and CTA.
                            ModulaBadge(title: "Recommended", tone: .accent)
                        }
                        if current {
                            ModulaBadge(title: "Current", tone: .muted)
                        }
                    }
                    Text(plan.tagline).font(.subheadline).foregroundStyle(.secondary)
                    if let reason = plan.recommendationReason {
                        Text(reason).font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    // Price is the second thing the eye lands on after the name (clear card hierarchy).
                    Text(PremiumDisplayPrice.line(plan: plan, billing: billing, applePrice: app.premiumPurchases.displayPrice(plan: plan, billing: billing)))
                        .font(.headline.monospacedDigit())
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(selected ? app.appearance.liveAccent : Color.secondary.opacity(0.6))
                    .accessibilityHidden(true)
            }
            .padding(ModulaSpacing.md)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous))
        }
        .buttonStyle(ModulaPressStyle(scale: 0.98))
        // Unselected cards sit on soft lavender glass; the selected one switches to the accent.
        .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous), interactive: true, tint: selected ? app.appearance.liveAccent.opacity(0.25) : ModulaBrandPalette.lavender.opacity(0.6), specular: true)
        .overlay {
            if selected {
                RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous)
                    .strokeBorder(app.appearance.liveAccent.opacity(0.85), lineWidth: 1.5)
                    .allowsHitTesting(false)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("premium.plan.\(plan.rawValue)")
    }
}

/// Primary call to action. Phase 1: opens the upgrade preview; buying is disabled ("Coming soon").
struct PremiumPrimaryButton: View {
    let plan: PremiumPlan
    let currentPlan: PremiumPlan
    /// Phase 1 before the upgrade flow exists: shows "Coming soon" and stays disabled.
    var comingSoon = false
    var identifier = "premium.continue"
    var action: () -> Void

    private var label: String {
        if currentPlan == plan { return "You’re on \(plan.shortTitle)" }
        return comingSoon ? "\(plan.shortTitle) · \(PremiumPricing.comingSoon)" : "Choose \(plan.shortTitle)"
    }

    var body: some View {
        Button(action: action) {
            // No local foreground colour: `modulaPrimaryCTA` owns it (inverted label on the solid primary fill
            // text on the outline when disabled — previously white-on-pale read as washed out).
            Text(label)
                .font(.body.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: ModulaLayout.ctaHeight)
                .contentShape(Capsule())
        }
        .buttonStyle(ModulaPressStyle(scale: 0.97))
        .modulaPrimaryCTA()
        .disabled(currentPlan == plan || comingSoon)
        .accessibilityIdentifier(identifier)
    }
}

// MARK: Comparison + FAQ rows

struct PremiumComparisonRowView: View {
    let row: PremiumComparisonRow
    let plan: PremiumPlan

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: row.symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(plan.tint)
                .frame(width: 30, height: 30)
                .background(plan.tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(row.area).font(.subheadline.weight(.semibold))
                Text(row.value(for: plan)).font(.subheadline)
                Text("Core: \(row.value(for: .core))").font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, ModulaSpacing.md)
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }
}

struct PremiumFAQRow: View {
    let item: PremiumFAQItem
    let expanded: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(item.question).font(.subheadline.weight(.semibold)).multilineTextAlignment(.leading)
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.down")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(expanded ? 180 : 0))
                }
                if expanded {
                    Text(item.answer)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .multilineTextAlignment(.leading)
                }
            }
            .padding(.horizontal, ModulaSpacing.md)
            .padding(.vertical, ModulaSpacing.sm)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(expanded ? "Expanded" : "Collapsed")
    }
}

#if DEBUG
/// Debug builds only: preview each plan locally. Never written to a real account or sent to the server.
struct PremiumDeveloperCard: View {
    let store: PremiumEntitlementStore
    @State private var enabled = PremiumFeatureFlags.premiumEnabled()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Developer preview — Debug only", systemImage: "hammer").font(.headline)
            VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                Toggle("Premium surface", isOn: $enabled)
                    .onChange(of: enabled) { _, value in store.setPremiumEnabled(value) }
                HStack {
                    Text("Preview plan")
                    Spacer()
                    Picker("Preview plan", selection: Binding(
                        get: { store.debugOverride ?? .core },
                        set: { store.setDebugOverride($0) }
                    )) {
                        ForEach(PremiumPlan.allCases) { Text($0.shortTitle).tag($0) }
                    }
                    .pickerStyle(.menu)
                    .accessibilityIdentifier("premium.debugPlan")
                }
                Text("Local presentation preview only. It never changes GreenField membership or substitutes for an Apple Sandbox purchase.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(ModulaSpacing.md)
            .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.orange.opacity(0.35), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
        }
        .accessibilityIdentifier("premium.developer")
    }
}
#endif

// MARK: - Reference redesign pieces

struct PremiumPromiseMasthead: View {
    @Environment(AppEnvironment.self) private var app
    var body: some View {
        HStack(alignment: .center, spacing: ModulaSpacing.xs) {
            VStack(alignment: .leading, spacing: 10) {
                Text("modula PREMIUM")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(app.appearance.liveAccent)
                    .padding(.horizontal, 10).frame(height: 24)
                    .background(app.appearance.liveAccent.opacity(0.12), in: Capsule())
                (Text("More possibilities with ") + Text("modula.").foregroundStyle(app.appearance.liveAccent))
                    .font(.title.weight(.bold))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text("Benefits first, sale later — Core stays complete.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            ZStack {
                Circle().fill(app.appearance.liveAccent.opacity(0.18)).blur(radius: 24)
                ModulaUnitMark(style: .glass(ModulaBrandPalette.lavenderDeep))
                    .frame(width: 76, height: 76)
            }
            .frame(width: 92, height: 96)
            .accessibilityHidden(true)
        }
        .padding(.top, ModulaSpacing.xs)
    }
}

struct PremiumBillingToggle: View {
    @Binding var selection: PremiumBilling
    var body: some View {
        ModulaSegmentedControl("Billing", selection: $selection, options: PremiumBilling.allCases,
                               identifier: { "premium.billing.\($0 == .monthly ? "monthly" : "yearly")" }) {
            $0 == .monthly ? "Monthly" : "Yearly"
        }
        .frame(width: 220)
    }
}

struct PremiumPlanColumn: View {
    let plan: PremiumPlan
    let billing: PremiumBilling
    let selected: Bool
    let current: Bool
    var action: () -> Void
    @Environment(AppEnvironment.self) private var app

    private var perks: [String] {
        let included = PremiumFeature.allCases.filter { $0.minimumPlan.rank <= plan.rank && $0.minimumPlan != .core }
        if plan == .core { return ["The full social OS", "Modules & Product Hub", "Moliboos & Studio"] }
        return Array(included.suffix(4).map(\.title))
    }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .center, spacing: ModulaSpacing.xs) {
                Group {
                    if let mark = PremiumBadgeAsset.profileMark(for: plan) {
                        Image(mark.rawValue).resizable().scaledToFit()
                    } else {
                        ModulaUnitMark(style: .glass(nil))
                    }
                }
                .frame(width: 52, height: 52)
                .accessibilityHidden(true)
                Text(plan.shortTitle).font(.headline)
                Text(PremiumDisplayPrice.line(plan: plan, billing: billing, applePrice: app.premiumPurchases.displayPrice(plan: plan, billing: billing)))
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .foregroundStyle(plan == .core ? Color.primary : app.appearance.liveAccent)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                Text(plan.tagline).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center).lineLimit(2)
                if plan.isPaid {
                    Text("PLANNED CATALOGUE").font(.caption2.weight(.bold)).tracking(0.8).foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(perks, id: \.self) { perk in
                        Label {
                            Text(perk).font(.caption2).lineLimit(2)
                        } icon: {
                            Image(systemName: plan == .core ? "checkmark.circle.fill" : "circle.dashed")
                                .font(.caption2)
                                .foregroundStyle(plan == .recommended ? app.appearance.liveAccent : .secondary)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, ModulaSpacing.xxs)
                Spacer(minLength: 6)
                Text(current ? "Current plan" : (selected ? "Selected" : "Choose"))
                    .font(.footnote.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 40)
                    .modulaPrimaryCTA()
                    .disabled(current || !selected)
            }
            .padding(ModulaSpacing.sm)
            .frame(width: 158, height: 344)
            .contentShape(RoundedRectangle(cornerRadius: ModulaRadius.panel, style: .continuous))
        }
        .buttonStyle(ModulaPressStyle(scale: 0.98))
        .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.panel, style: .continuous), interactive: true, tint: selected ? app.appearance.liveAccent.opacity(0.18) : nil, specular: true)
        .overlay {
            RoundedRectangle(cornerRadius: ModulaRadius.panel, style: .continuous)
                .strokeBorder(selected ? app.appearance.liveAccent : .clear, lineWidth: 1.5)
                .allowsHitTesting(false)
        }
        .overlay(alignment: .top) {
            if plan == .recommended {
                Text("Recommended")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, ModulaSpacing.xs).frame(height: 20)
                    .background(app.appearance.liveAccent, in: Capsule())
                    .offset(y: -10)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("premium.plan.\(plan.rawValue)")
    }
}

struct PremiumWhatYouGetGrid: View {
    var onSeeAll: () -> Void
    @Environment(AppEnvironment.self) private var app
    private let items: [(String, String, PremiumBadgeAsset)] = [
        ("Membership mark", "Live with confirmed membership", .pearl),
        ("Identity plate", "Planned", .frame),
        ("In-Mail", "Live; allowance planned", .inMail),
        ("Activity", "Counted; visitors not tracked", .analytics),
        ("Modules", "Premium limits planned", .tokens),
        ("Scenes", "Planned", .sparkle),
        ("Early access", "Planned", .ticket),
        ("Moliboos", "Planned; bonded never sold", .gift)
    ]
    var body: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            HStack {
                Text("Being built").font(.title3.bold()).accessibilityAddTraits(.isHeader)
                Spacer()
                Button(action: onSeeAll) {
                    HStack(spacing: ModulaSpacing.xxs) { Text("Catalogue"); Image(systemName: "chevron.right") }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, ModulaSpacing.sm).frame(height: 30)
                        .overlay(Capsule().strokeBorder(app.appearance.liveAccent.opacity(0.4)))
                        .frame(minHeight: 44)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8, alignment: .top), count: 4), spacing: 14) {
                ForEach(items, id: \.0) { item in
                    VStack(spacing: 6) {
                        Image(item.2.rawValue)
                            .resizable().scaledToFit()
                            .frame(width: 34, height: 34)
                            .frame(width: 54, height: 54)
                            .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous), interactive: false, specular: true)
                        Text(item.0).font(.caption.weight(.semibold)).multilineTextAlignment(.center).lineLimit(1).minimumScaleFactor(0.8)
                        Text(item.1).font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.center).lineLimit(2)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

struct PremiumStickyCTA: View {
    let plan: PremiumPlan
    let billing: PremiumBilling
    let currentPlan: PremiumPlan
    var action: () -> Void
    @Environment(AppEnvironment.self) private var app
    var body: some View {
        Button(action: action) {
            HStack(spacing: ModulaSpacing.sm) {
                VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                    Text(currentPlan == plan ? "You’re on \(plan.shortTitle)" : "See \(plan.title)")
                        .font(.headline)
                    Text(PremiumDisplayPrice.line(plan: plan, billing: billing, applePrice: app.premiumPurchases.displayPrice(plan: plan, billing: billing)))
                        .font(.caption)
                        .opacity(0.85)
                }
                Spacer(minLength: 8)
                Image(systemName: "arrow.right")
                    .font(.body.weight(.bold))
                    .frame(width: 44, height: 44)
                    .background(.white.opacity(0.22), in: Circle())
            }
            .padding(.leading, 20).padding(.trailing, ModulaSpacing.xs)
            .frame(maxWidth: .infinity, minHeight: 62)
            .contentShape(Capsule())
        }
        .buttonStyle(ModulaPressStyle(scale: 0.98))
        .modulaPrimaryCTA()
        .padding(.horizontal, ModulaLayout.contentInset)
        .padding(.bottom, ModulaSpacing.xs)
        .background {
            // Audit #10: the pill floated over the tier cards with their
            // feature lists reading through around it. A frosted bar behind
            // the pill hides whatever scrolls beneath the CTA band.
            Rectangle()
                .fill(.ultraThinMaterial)
                .ignoresSafeArea(edges: [.horizontal, .bottom])
        }
        .accessibilityIdentifier("premium.continue")
    }
}
