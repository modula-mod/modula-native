import SwiftUI

// MARK: - Shared chrome

enum PremiumAudience: String, CaseIterable, Identifiable {
    case personal, business
    var id: String { rawValue }
    var title: String { self == .personal ? "Personal" : "Business" }
    /// Personal is the three individual plans. Business is Studio, so the picker stays short (Hick).
    var plans: [PremiumPlan] {
        self == .personal ? [.plus, .horizon, .horizonPlus] : [.studio]
    }
}

struct PremiumMasthead: View {
    var eyebrow: String
    var title: String
    var subtitle: String
    var unit: ModulaUnitMark.Style = .glass(ModulaBrandPalette.lavenderDeep)
    @Environment(AppEnvironment.self) private var app

    /// One calm header for every Premium page: same inset, alignment and
    /// height family as the rest of Settings, so moving through the flow
    /// does not jump between a wordmark, a stage and a scene. The Unit is
    /// still; there is no floating ghost to leave behind on navigation.
    var body: some View {
        HStack(alignment: .center, spacing: ModulaSpacing.md) {
            VStack(alignment: .leading, spacing: 5) {
                Text(eyebrow)
                    .font(.caption2.weight(.bold))
                    .tracking(1.6)
                    .foregroundStyle(app.appearance.liveAccent)
                Text(title)
                    .font(.title2.weight(.bold))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            ModulaUnitMark(style: unit)
                .frame(width: 58, height: 58)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// The Modula Unit floating over a soft lavender glass pedestal (Horizon / Compare / Choose plan
/// references). Decorative only: hidden from VoiceOver. Reduce Motion keeps it still; Reduce
/// Transparency gets an opaque backdrop and pedestal via `modulaGlass`'s fallback.
struct PremiumUnitStage: View {
    var unit: ModulaUnitMark.Style = .glass(ModulaBrandPalette.lavenderDeep)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var scheme
    @State private var floating = false

    private typealias Metrics = ModulaPremiumMetrics
    private var stageShape: RoundedRectangle { RoundedRectangle(cornerRadius: ModulaRadius.xl, style: .continuous) }

    var body: some View {
        ZStack(alignment: .bottom) {
            stageShape.fill(backdrop)
            VStack(spacing: -Metrics.pedestalHeight / 2) {
                ModulaUnitMark(style: unit)
                    .frame(width: Metrics.unitSize, height: Metrics.unitSize)
                    .shadow(color: ModulaBrandPalette.lavenderDeep.opacity(0.32), radius: ModulaSpacing.md, y: ModulaSpacing.xs)
                    .offset(y: -Metrics.pedestalLift - (floating ? Metrics.floatAmplitude : 0))
                    .zIndex(1)
                pedestal
            }
            .padding(.bottom, ModulaSpacing.lg)
        }
        .frame(maxWidth: .infinity)
        .frame(height: Metrics.heroStageHeight)
        .clipShape(stageShape)
        .overlay(stageShape.strokeBorder(Color.white.opacity(reduceTransparency ? 0 : 0.35), lineWidth: 0.8))
        .accessibilityHidden(true)
        .onAppear { startFloating() }
        .onChange(of: reduceMotion) { _, _ in startFloating() }
    }

    /// Lavender mist in light mode, a deep lavender wash in dark mode; flat under Reduce Transparency.
    private var backdrop: LinearGradient {
        let top = scheme == .dark ? ModulaBrandPalette.lavenderDeep.opacity(0.28) : ModulaBrandPalette.lavenderMist
        let bottom = scheme == .dark ? ModulaBrandPalette.lavenderDeep.opacity(0.10) : ModulaBrandPalette.lavender.opacity(0.55)
        return LinearGradient(colors: reduceTransparency ? [top, top] : [top, bottom], startPoint: .top, endPoint: .bottom)
    }

    private var pedestal: some View {
        ZStack {
            // Soft contact shadow under the disc.
            Ellipse()
                .fill(ModulaBrandPalette.lavenderDeep.opacity(0.18))
                .frame(width: Metrics.pedestalWidth, height: Metrics.pedestalHeight)
                .offset(y: ModulaSpacing.xxs)
                .blur(radius: reduceTransparency ? 0 : ModulaSpacing.xxs)
            // Glass disc the Unit rests on.
            Color.clear
                .frame(width: Metrics.pedestalWidth, height: Metrics.pedestalHeight)
                .modulaGlass(in: Ellipse(), interactive: false, tint: ModulaBrandPalette.lavender, specular: true)
        }
    }

    private func startFloating() {
        guard !reduceMotion else {
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) { floating = false }
            return
        }
        withAnimation(.easeInOut(duration: Metrics.floatSeconds).repeatForever(autoreverses: true)) {
            floating = true
        }
    }
}

struct PremiumDisclaimerText: View {
    var body: some View {
        Text(PremiumCatalog.membershipDisclaimer)
            .font(.footnote)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
            .accessibilityIdentifier("premium.disclaimer")
    }
}

// MARK: - Compare

struct PremiumCompareView: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var store = PremiumEntitlementStore.shared

    private let plans = PremiumPlan.allCases

    var body: some View {
        SettingsScrollCanvas {
            PremiumMasthead(
                eyebrow: "PREMIUM",
                title: "Compare plans",
                subtitle: "The planned catalogue, side by side. Core is complete today; no paid plan is on sale."
            )
            ModulaSegmentedControl("Billing", selection: $store.selectedBilling, segments: [(PremiumBilling.monthly, "Monthly"), (PremiumBilling.annual, "Yearly")])
            .accessibilityIdentifier("premium.comparePicker")

            // Sticky first column: the feature names stay put while the plan columns scroll
            // horizontally, so no row is ever truncated off-screen.
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    Color.clear.frame(width: Self.areaWidth, height: Self.headerHeight)
                    ForEach(PremiumCatalog.comparison) { row in
                        Text(row.area)
                            .font(.caption.weight(.semibold))
                            .lineLimit(2)
                            .frame(width: Self.areaWidth, height: Self.rowHeight, alignment: .leading)
                    }
                }
                .padding(.leading, ModulaSpacing.sm)
                ScrollView(.horizontal, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 0) {
                        header
                        ForEach(PremiumCatalog.comparison) { row in
                            rowView(row)
                        }
                    }
                }
                .modulaHorizontalRail()
                .modulaHorizontalEdgeFade()
            }
            .padding(.vertical, ModulaSpacing.xs)
            .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous), interactive: false, tint: ModulaBrandPalette.lavender, specular: true)
            .accessibilityIdentifier("premium.compare.table")

            Text("Planned catalogue — not a list of live benefits. Everything in Core stays free, and only the membership mark is live with a confirmed membership today.")
                .font(.footnote)
                .foregroundStyle(.secondary)

            PremiumPrimaryButton(
                plan: store.selectedPlan,
                currentPlan: store.plan,
                comingSoon: app.premiumPurchases.displayPrice(plan: store.selectedPlan, billing: store.selectedBilling) == nil,
                identifier: "premium.compare.choose"
            ) {
                app.navigation.open(.settings(.premium(.purchase)))
            }
            Text(PremiumDisplayPrice.note)
                .font(.footnote)
                .foregroundStyle(.secondary)
            PremiumDisclaimerText()
        }
        .navigationTitle("Compare plans")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("premium.compare")
        .task { await app.premiumPurchases.prepare() }
    }

    private static let areaWidth = ModulaPremiumMetrics.compareAreaWidth
    private static let columnWidth = ModulaPremiumMetrics.compareColumnWidth + 18
    private static let headerHeight = ModulaPremiumMetrics.compareHeaderHeight + 28
    private static let rowHeight = ModulaPremiumMetrics.compareRowHeight

    private var header: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(plans) { plan in
                Button {
                    withAnimation(ModulaMotion.animation(.selection, personality: app.appearance.motion, reduceMotion: reduceMotion)) {
                        store.selectedPlan = plan
                    }
                } label: {
                    VStack(spacing: ModulaSpacing.xxs) {
                        if plan == .recommended {
                            // One labelled recommendation (Von Restorff), in the accent only.
                            Text("Recommended")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Color.white)
                                .padding(.horizontal, ModulaSpacing.xs)
                                .padding(.vertical, ModulaSpacing.hairline)
                                .background(app.appearance.liveAccent, in: Capsule())
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        Text(plan.shortTitle)
                            .font(.caption.weight(.semibold))
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                        Text(headerPrice(plan))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .frame(width: Self.columnWidth, height: Self.headerHeight)
                    .background(plan == store.selectedPlan ? app.appearance.liveAccent.opacity(0.14) : Color.clear)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(plan == store.selectedPlan ? .isSelected : [])
            }
        }
    }

    private func headerPrice(_ plan: PremiumPlan) -> String {
        PremiumDisplayPrice.line(plan: plan, billing: store.selectedBilling,
                                 applePrice: app.premiumPurchases.displayPrice(plan: plan, billing: store.selectedBilling))
    }

    private func rowView(_ row: PremiumComparisonRow) -> some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(plans) { plan in
                Text(row.value(for: plan))
                    .font(.caption2)
                    .lineLimit(3)
                    .minimumScaleFactor(0.85)
                    .multilineTextAlignment(.center)
                    .frame(width: Self.columnWidth, height: Self.rowHeight, alignment: .center)
                    .background(plan == store.selectedPlan ? app.appearance.liveAccent.opacity(0.08) : Color.clear)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(row.area)
    }
}

// MARK: - Horizon intro

struct PremiumIntroView: View {
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        SettingsScrollCanvas {
            PremiumMasthead(
                eyebrow: "HORIZON",
                title: "More reach. More room. More expression.",
                subtitle: "What Horizon is being built to add, with live and planned pieces named separately. Core does not get smaller."
            )
            ModulaGlassGroup(spacing: ModulaSpacing.xs) {
                VStack(spacing: 0) {
                    ForEach(Array(Self.rows.enumerated()), id: \.offset) { index, row in
                        PremiumIntroRow(symbol: row.symbol, title: row.title, detail: row.detail) {
                            app.navigation.open(.settings(.premium(.compare)))
                        }
                        if index < Self.rows.count - 1 { TelegramDivider() }
                    }
                }
                .padding(.horizontal, ModulaSpacing.xxs)
                .padding(.vertical, ModulaSpacing.xxs)
                // Soft lavender glass card (Gestalt common region: the five benefits read as one group).
                .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous), interactive: false, tint: ModulaBrandPalette.lavender, specular: true)
            }
            // The one solid accent CTA on the page (Von Restorff); full width in the thumb zone (Fitts).
            Button {
                app.navigation.open(.settings(.premium(.compare)))
            } label: {
                Text("Explore plans")
                    .font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: ModulaLayout.ctaHeight)
                    .contentShape(Capsule())
            }
            .buttonStyle(ModulaPressStyle(scale: 0.97))
            .modulaPrimaryCTA()
            .accessibilityIdentifier("premium.intro.explore")
            Button("Maybe later") { app.navigation.close() }
                .font(.body.weight(.semibold))
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, minHeight: ModulaLayout.minimumTouch)
                .accessibilityIdentifier("premium.intro.later")
            PremiumDisclaimerText()
        }
        .navigationTitle("Horizon")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("premium.intro")
    }

    /// Catalogue facts for Horizon, plus an honest coming-soon where the backend does not exist.
    private static let rows: [(symbol: String, title: String, detail: String)] = [
        ("envelope", "In-Mail to connect with anyone", "\(PremiumPlan.horizon.inMailCreditsPerMonth) credits a month on the Horizon catalogue. A live allowance isn’t available yet."),
        ("chart.bar", "\(PremiumPlan.horizon.visitorHistoryDays)-day activity insights", "Coming soon. Identity visitors aren’t tracked."),
        ("shippingbox", "Unlimited modules", "Planned. Modules you already installed stay, and no Premium cap is enforced today."),
        ("person.crop.rectangle", "Premium identity customisation", "Planned — the identity plate and QR card styles are not live yet."),
        ("headphones", "Priority support", "Coming soon.")
    ]
}

private struct PremiumIntroRow: View {
    var symbol: String
    var title: String
    var detail: String
    var action: () -> Void
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        Button(action: action) {
            HStack(spacing: ModulaSpacing.sm) {
                Image(systemName: symbol)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .frame(width: ModulaLayout.listRowIconWidth + ModulaSpacing.xxs, height: ModulaLayout.listRowIconWidth + ModulaSpacing.xxs)
                    .background(app.appearance.liveAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: ModulaRadius.small, style: .continuous))
                VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                    Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                    Text(detail).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                }
                Spacer(minLength: ModulaSpacing.xs)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.vertical, ModulaSpacing.sm)
            .padding(.horizontal, ModulaSpacing.xs)
            .frame(minHeight: ModulaLayout.listRowMinHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
