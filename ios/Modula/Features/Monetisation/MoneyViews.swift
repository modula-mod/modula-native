import SwiftUI

// MARK: - modula Money v1 surfaces (tips only, invisible until real)
//
// Every surface here asks `MoneyGate` first and renders nothing it has
// not been positively told exists. A normal user today gets no row, no
// button, no hint and no empty state: the server sends no money
// capability, no publishable key, no age assurance, no quote and no
// per-creator eligibility. A DEBUG build, or a viewer a fresh server
// status explicitly calls a developer, may look at the real UI, marked
// not working on every
// surface, with every payment action disabled and no amount presented
// as real.
//
// Nothing here connects a payments provider, calls Stripe, draws a card
// field, holds a balance, or computes a fee. Figures come from a server
// quote or a server receipt, or they are absent. The long-press heart
// is deliberately not wired: on a post it is already the exclusive
// reaction picker (`exclusiveReactionLongPress` in PostActionRail), so
// taking it for tips would break reactions and risk the feed gestures.
// The accessible Tip button is the primary path; the gesture needs its
// own decision once the button path is proven with real test money.

/// Loads the one status every Money surface gates on. A failed read is
/// nil, which the gate hides in every build -- never a preview, because
/// the account it failed for could be a minor.
@MainActor
func loadMoneyStatus(_ app: AppEnvironment) async -> (MonetisationStatus?, Date?) {
    guard app.auth.isSignedIn else { return (nil, nil) }
    // The identity this read is for. Surfaces already clear their status
    // and re-task on a switch, but a read in flight across one must never
    // hand the previous identity's answer -- developer signal included --
    // to the next. A landed-after-switch read is dropped whole.
    let identity = moneyIdentityKey(app)
    do {
        let status = try await MonetisationService(client: app.client).status()
        guard moneyIdentityKey(app) == identity else { return (nil, nil) }
        return (status, Date())
    } catch {
        return (nil, nil)
    }
}

/// Account plus acting identity, so a Money task keyed on it re-asks the
/// gate after an identity switch instead of keeping the last identity's
/// answer for the rest of the freshness window.
@MainActor
func moneyIdentityKey(_ app: AppEnvironment) -> String {
    "\(app.auth.account?.accountId ?? "")|\(app.actingActor.actingActorId ?? "")"
}

/// A zero-size, invisible view that keeps a gated Money surface (and
/// the `.task` that asks the gate) alive while the gate still says
/// hidden. This is the 5410bd30 root cause, and it is worth naming:
/// the panel door and every Tip entry began with no status, so the
/// gate said hidden, so the body was an `EmptyView` (or an empty
/// `Group`) -- and SwiftUI does not run `.task` for a view that is
/// not there. The status read therefore never happened, in any
/// build, so a DEBUG phone showed no Money option anywhere even
/// though DEBUG is developer mode and the status route exists and
/// decodes. `MessageSmartChips` already carries the same anchor for
/// the same reason. The anchor changes no permission: the gate is
/// untouched, a normal user still gets no row, button, hint or
/// teaser, an explicit minor still gets nothing, and a failed or
/// stale read still hides everything. It only lets the question be
/// asked.
struct MoneyGateTaskAnchor: View {
    static let size: CGFloat = 0

    var body: some View {
        Color.clear
            .frame(width: Self.size, height: Self.size)
            .accessibilityHidden(true)
    }
}

/// The not-working mark a developer build carries on every Money surface.
struct MoneyDeveloperBanner: View {
    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text("Developer preview — not working")
                    .font(.subheadline.weight(.semibold))
                Text("Payments aren't connected yet. This is the real Money UI to look at; nothing here can send, receive or pay out money, and no amount shown is real.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } icon: {
            Image(systemName: "hammer")
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("money.developerPreview")
    }
}

// MARK: - Doors to your own Money panel

/// The Money door, in Settings and on your own identity. Absent for a
/// normal user until a fresh server status says payments are real;
/// present and marked in a developer build.
struct MoneyPanelDoor: View {
    enum Style { case settings, identity }
    var style: Style = .settings

    @Environment(AppEnvironment.self) private var app
    @State private var status: MonetisationStatus?
    @State private var fetchedAt: Date?
    @State private var showsPanel = false

    private var visibility: MoneyVisibility {
        MoneyGate.ownPanel(
            status: status, fetchedAt: fetchedAt,
            developerMode: SettingsEligibility.currentDeveloperMode)
    }

    var body: some View {
        ZStack {
            MoneyGateTaskAnchor()
            switch visibility {
            case .hidden:
                EmptyView()
            case .developerPreview, .live:
                door
            }
        }
        .task(id: moneyIdentityKey(app)) {
            status = nil; fetchedAt = nil
            (status, fetchedAt) = await loadMoneyStatus(app)
        }
        .sheet(isPresented: $showsPanel) {
            ModulaSheet(sizing: .full) {
                // Re-fetched and re-gated on open: a door rendered before
                // the freshness window ran out, or before a kill switch,
                // can never present its stale snapshot.
                MoneyPanelHost()
            }
            .modulaSheetStyle()
        }
    }

    @ViewBuilder
    private var door: some View {
        let preview = visibility == .developerPreview
        switch style {
        case .settings:
            SettingsGroup(title: "Money") {
                SettingsTileRow(
                    title: "Money",
                    subtitle: preview ? "Developer preview — not working" : "Tips and receipts",
                    symbol: "heart.circle.fill"
                ) { showsPanel = true }
                .accessibilityIdentifier("settings.money")
            }
        case .identity:
            Button {
                showsPanel = true
                HapticEngine.shared.play(.selection)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "heart.circle")
                    Text("Money").font(.subheadline.weight(.semibold))
                    Spacer()
                    Text(preview ? "Developer preview — not working" : "Tips and receipts")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 6)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("identity.money")
        }
    }
}

// MARK: - The Money panel

/// Sheet host for the panel: it re-asks the gate with a fresh read rather
/// than trusting the door that opened it, exactly like the comment tip
/// host. Hidden dismisses at once -- no Money title, no permanent spinner.
struct MoneyPanelHost: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var status: MonetisationStatus?
    @State private var fetchedAt: Date?
    @State private var loaded = false

    private var visibility: MoneyVisibility {
        MoneyGate.ownPanel(
            status: status, fetchedAt: fetchedAt,
            developerMode: SettingsEligibility.currentDeveloperMode)
    }

    var body: some View {
        Group {
            if visibility.isVisible {
                MoneyPanelView(visibility: visibility, status: status)
            } else if loaded {
                Color.clear.onAppear { dismiss() }
            } else {
                ProgressView().padding(20)
            }
        }
        .task(id: moneyIdentityKey(app)) {
            loaded = false; status = nil; fetchedAt = nil
            (status, fetchedAt) = await loadMoneyStatus(app)
            loaded = true
        }
    }
}

/// A panel, not a tab: Money earns a tab only when there is a real
/// provider-held balance, and v1 has none -- so the hero carries the
/// state, never a balance, and no fake zero is dressed as earnings.
/// Below it: quick actions in their honest states (the Finance door
/// among them), activity, and one calm "How Money will work" card
/// carrying payout status and every rule of a tip. The full honest
/// sentences stay one tap away; the home wears designed cards and
/// icon rows, not walls of text (Andrei, 2026-12-18: "Money shows
/// now, but nothing fancy, not so nice, so we need UI, actual nice
/// UI"; and on the first designed pass, 2026-12-18 20:40: "at least
/// they could see a nice UI. Not this.").
struct MoneyPanelView: View {
    let visibility: MoneyVisibility
    let status: MonetisationStatus?

    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var activity: [MoneyActivityRow]?
    @State private var activityFailed = false
    @State private var receipt: MoneyActivityRow?
    @State private var showsFinance = false
    @State private var financePendingRoute: AppRoute?
    @State private var showsHelp = false
    @State private var payoutAboutExpanded = false

    var body: some View {
        // Handed hidden this renders nothing at all, whoever presented it.
        if visibility == .hidden {
            EmptyView()
        } else {
            panel
        }
    }

    private var panel: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Money")
                    .font(.title.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
                MoneyHeroCard(visibility: visibility)
                quickActions
                activitySection
                howMoneyWorksSection
                Button("Done") { dismiss() }
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .padding(20)
        }
        .accessibilityIdentifier("money.panel")
        .task { await loadActivity() }
        .sheet(item: $receipt) { row in
            ModulaSheet(sizing: .form) { MoneyReceiptView(row: row) }
                .modulaSheetStyle()
        }
        .sheet(isPresented: $showsHelp) {
            ModulaSheet(sizing: .form) {
                MoneyHelpView(limitsLine: limitsLine)
            }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $showsFinance, onDismiss: {
            if let route = financePendingRoute {
                financePendingRoute = nil
                dismiss()
                app.navigation.open(route)
            }
        }) {
            Group {
                ModulaSheet(sizing: .full) {
                    FinanceDiscoverySheet { route in
                        financePendingRoute = route
                        showsFinance = false
                    }
                }
            }
            .modulaSheetStyle()
        }
    }

    // MARK: Quick actions

    /// Three designed tiles. Tip someone and Payouts are status tiles:
    /// visible, honest about not working, and not buttons, because in
    /// v1 tipping starts on a post or an identity and payouts have no
    /// destination until a provider is connected. Finance is the one
    /// real door, exactly as it was when it stood as its own section.
    private var quickActions: some View {
        HStack(alignment: .top, spacing: 10) {
            actionTile(
                symbol: "heart",
                title: "Tip someone",
                caption: visibility == .developerPreview ? "Not connected" : "On posts and identities",
                identifier: "money.quickTip")
            actionTile(
                symbol: "building.columns",
                title: "Payouts",
                caption: (status?.money?.onboarding ?? .unknown).title,
                identifier: "money.quickPayouts")
            Button {
                showsFinance = true
                HapticEngine.shared.play(.selection)
            } label: {
                actionTileLabel(
                    symbol: "banknote",
                    title: "Finance",
                    caption: "Bookkeeping and invoices")
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("money.finance")
        }
        .accessibilityIdentifier("money.quickActions")
    }

    private func actionTile(
        symbol: String, title: String, caption: String, identifier: String
    ) -> some View {
        actionTileLabel(symbol: symbol, title: title, caption: caption)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier(identifier)
    }

    /// One tile treatment for all three actions: the shared lit disc --
    /// the live accent at rest behind a primary glyph, the treatment
    /// `ModulaListRow` carries -- over the shared card surface, so the
    /// row reads as one designed set instead of three clip-art icons.
    /// The spacers centre the group vertically and every tile fills
    /// the row's height, so a two-line caption on one tile can no
    /// longer leave the three tiles uneven.
    private func actionTileLabel(
        symbol: String, title: String, caption: String
    ) -> some View {
        VStack(spacing: 8) {
            Spacer(minLength: 0)
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 40, height: 40)
                .background(Circle().fill(app.appearance.liveAccent.opacity(0.12)))
                .accessibilityHidden(true)
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(caption)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .settingsThemeSurface(radius: 18)
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: Activity

    // Activity and receipts. Only a live panel reads the ledger: a
    // developer preview must not present rows from a system with no
    // payments provider behind it.
    @ViewBuilder
    private var activitySection: some View {
        SettingsGroup(title: "Activity") {
            if visibility == .developerPreview {
                emptyState(
                    symbol: "receipt",
                    title: "No receipts to show",
                    detail: "Payments aren't connected yet. When tips are real, every tip you send or receive will have its receipt here.")
            } else if activityFailed {
                emptyState(
                    symbol: "wifi.exclamationmark",
                    title: "Couldn't load your tip activity",
                    detail: "Nothing is guessed in the meantime — check your connection and open Money again.")
            } else if let activity {
                if activity.isEmpty {
                    emptyState(
                        symbol: "receipt",
                        title: "No tips yet",
                        detail: "When you send or receive a tip, the receipt will be here.")
                } else {
                    ForEach(Array(activity.enumerated()), id: \.element.id) { index, row in
                        if index > 0 { Divider().padding(.leading, 14) }
                        Button { receipt = row } label: {
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(row.title).foregroundStyle(.primary)
                                    Text(row.subtitle)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 8)
                                Text(row.formattedAmount)
                                    .monospacedDigit()
                                    .foregroundStyle(.primary)
                                Image(systemName: "chevron.right")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.secondary)
                            }
                            .frame(minHeight: 52)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("money.activity.\(row.id)")
                    }
                }
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .accessibilityLabel("Loading tip activity")
            }
        }
    }

    /// A compact empty state: a small lit disc beside the words, one
    /// short block inside the group card -- an honest "nothing here
    /// yet" without a whole panel of centred grey text.
    private func emptyState(symbol: String, title: String, detail: String) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 38, height: 38)
                .background(Color.secondary.opacity(0.12), in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold))
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    // MARK: How Money will work

    private var limitsLine: String {
        visibility == .live
            ? "Tip limits come from the server and haven't been sent yet, so no limit is stated here."
            : "Tip limits come from the server when payments are real, so no amount is stated in this preview."
    }

    /// Everything the home has to say about payouts, tax and the
    /// rules of a tip, in one calm card of short rows. Nothing the two
    /// old sections said is dropped: payout status and any figures
    /// the server actually sent, the provider owning the checks, tips
    /// as income, the About disclosure, the live limits, and every
    /// rule the Limits and help section carried. The full sentences
    /// sit behind "Full details"; the home no longer wears them as
    /// two walls of grey paragraphs.
    @ViewBuilder
    private var howMoneyWorksSection: some View {
        let onboarding = status?.money?.onboarding ?? .unknown
        SettingsGroup(title: "How Money will work") {
            factRow(symbol: "building.columns", title: onboarding.title, subtitle: onboarding.detail)
            if visibility == .live, let money = status?.money {
                Divider().padding(.leading, 54)
                // Provider figures only, each only when sent. Pending is
                // never presented as available, and neither is a balance.
                if let pending = money.pendingPayoutMinor {
                    amountRow("Pending payout", minor: pending,
                              currency: money.tipCurrency ?? status?.currency ?? "")
                }
                if let paid = money.paidOutMinor {
                    amountRow("Paid out", minor: paid,
                              currency: money.tipCurrency ?? status?.currency ?? "")
                }
                if money.pendingPayoutMinor == nil && money.paidOutMinor == nil {
                    factRow(symbol: "tray", title: "No payout figures yet",
                            subtitle: "The server hasn't sent pending or paid-out figures, so none are shown.")
                }
            }
            Divider().padding(.leading, 54)
            factRow(symbol: "person.text.rectangle", title: "Checks are the provider's",
                    subtitle: "Identity checks, payout details and tax forms belong to the payments provider.")
            Divider().padding(.leading, 54)
            factRow(symbol: "doc.text", title: "Tips are income",
                    subtitle: "You're responsible for your tax.")
            Divider().padding(.leading, 54)
            factRow(symbol: "gift", title: "A tip is a gift",
                    subtitle: "It doesn't unlock anything.")
            Divider().padding(.leading, 54)
            factRow(symbol: "lock", title: "Private by default",
                    subtitle: "It won't appear on your identity.")
            Divider().padding(.leading, 54)
            factRow(symbol: "percent", title: "modula takes 0%",
                    subtitle: "No modula fee is taken from a tip.")
            Divider().padding(.leading, 54)
            factRow(symbol: "hand.raised", title: "18+ only",
                    subtitle: "To send and to receive.")
            Divider().padding(.leading, 54)
            factRow(symbol: "arrow.uturn.backward", title: "Usually can't be taken back",
                    subtitle: "Every receipt carries the payments provider's reference for help with that tip.")
            Divider().padding(.leading, 54)
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { payoutAboutExpanded.toggle() }
                HapticEngine.shared.play(.selection)
            } label: {
                HStack(spacing: 12) {
                    SettingsIconTile(symbol: "info.circle")
                    Text("About payouts and tax")
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.down")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(payoutAboutExpanded ? 180 : 0))
                }
                .frame(minHeight: 52)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("money.payouts.about")
            if payoutAboutExpanded {
                Text("Tips are income. You're responsible for your tax. Identity checks, payout details and tax forms belong to the payments provider — modula never sees or stores them.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.bottom, 10)
                    .accessibilityIdentifier("money.payouts.aboutText")
            }
            if visibility == .live, let money = status?.money,
               money.tipMinimumMinor != nil || money.tipMaximumMinor != nil {
                Divider().padding(.leading, 54)
                let currency = money.tipCurrency ?? status?.currency ?? ""
                if let minimum = money.tipMinimumMinor {
                    amountRow("Smallest tip", minor: minimum, currency: currency)
                }
                if let maximum = money.tipMaximumMinor {
                    if money.tipMinimumMinor != nil { Divider().padding(.leading, 14) }
                    amountRow("Largest tip at once", minor: maximum, currency: currency)
                }
            }
            Divider().padding(.leading, 54)
            SettingsTileRow(
                title: "Full details", subtitle: limitsLine, symbol: "questionmark.circle"
            ) { showsHelp = true }
            .accessibilityIdentifier("money.help.details")
        }
    }

    // MARK: Rows

    private func factRow(symbol: String, title: String, subtitle: String) -> some View {
        HStack(spacing: 12) {
            SettingsIconTile(symbol: symbol)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).fixedSize(horizontal: false, vertical: true)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .frame(minHeight: 52)
        .accessibilityElement(children: .combine)
    }

    private func amountRow(_ label: String, minor: Int, currency: String) -> some View {
        HStack(spacing: 12) {
            Text(label)
            Spacer(minLength: 8)
            Text(currency.isEmpty ? "—" : SettingsMoney.format(minor: minor, currency: currency))
                .monospacedDigit()
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
    }

    private func loadActivity() async {
        guard visibility == .live, app.auth.isSignedIn else { return }
        do {
            let service = MonetisationService(client: app.client)
            async let sentTips = service.tips(role: "sent")
            async let receivedTips = service.tips(role: "received")
            let sent = try await sentTips
            let received = try await receivedTips
            let rows = sent.map { MoneyActivityRow(tip: $0, direction: .sent) }
                + received.map { MoneyActivityRow(tip: $0, direction: .received) }
            activity = rows.sorted { $0.tip.createdAt > $1.tip.createdAt }
        } catch {
            activityFailed = true
        }
    }
}

/// The header card at the top of the Money home: the real flower
/// mark and wordmark on the same tinted glass the Premium hero
/// carries, the state told once and plainly, and the three facts as
/// quiet pills. There is deliberately no balance and no amount on
/// it, in any state: v1 holds no provider balance, and a developer
/// preview must never dress an invented figure as money. The
/// developer mark rides the card as a small chip instead of the old
/// grey box. (The first designed pass wore a flat teal gradient and
/// a heart watermark; Andrei, 2026-12-18 20:40: "at least they could
/// see a nice UI. Not this.")
struct MoneyHeroCard: View {
    let visibility: MoneyVisibility

    private var isPreview: Bool { visibility == .developerPreview }

    var body: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            HStack(alignment: .center, spacing: ModulaSpacing.sm) {
                ModulaUnitMark(style: .glass(ModulaBrandPalette.lavenderDeep))
                    .frame(width: 40, height: 40)
                    .accessibilityHidden(true)
                ModulaWordmark(height: 15)
                Spacer(minLength: 8)
                if isPreview {
                    Label("Developer preview — not working", systemImage: "hammer")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(Color.primary.opacity(0.07), in: Capsule())
                        .accessibilityIdentifier("money.developerPreview")
                }
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(isPreview ? "Payments aren't connected yet" : "Tips are live")
                    .font(.title3.weight(.semibold))
                Text(isPreview
                     ? "This is the real Money home to look at. Nothing here can send, receive or pay out money, and no amount shown is real."
                     : "Tips are on for your account, with a server quote before every tip.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 6) {
                heroPill("heart", "Tips only")
                heroPill("percent", "0% modula fee")
                heroPill("hand.raised", "18+")
            }
        }
        .padding(ModulaSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous),
                     interactive: false, tint: ModulaBrandPalette.lavender, specular: true)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(isPreview
            ? "modula Money. Payments aren't connected yet. Developer preview, not working."
            : "modula Money. Tips are live.")
        .accessibilityIdentifier("money.hero")
    }

    private func heroPill(_ symbol: String, _ text: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.primary.opacity(0.06), in: Capsule())
            .accessibilityHidden(true)
    }
}

/// The full honest text behind the home's tidy rows, one tap away:
/// nothing the old wall-of-text panel said is lost, it just no longer
/// has to be worn on the home itself.
struct MoneyHelpView: View {
    let limitsLine: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Money details")
                    .font(.title3.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                detailSection("Limits", limitsLine)
                detailSection("Tips",
                    "A tip is a gift. It doesn't unlock anything, it is private by default, and modula takes 0% of it. Tips are 18+ only, to send and to receive, and usually can't be taken back. Every receipt will carry the payments provider's reference for help with that tip.")
                detailSection("Payouts and tax",
                    "Tips are income. You're responsible for your tax. Identity checks, payout details and tax forms belong to the payments provider — modula never sees or stores them.")
                Button("Done") { dismiss() }
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .padding(20)
        }
        .accessibilityIdentifier("money.help")
    }

    private func detailSection(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.footnote.weight(.semibold))
                .tracking(0.4)
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
                .accessibilityAddTraits(.isHeader)
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}


/// One server tip row, either direction. The server sends account ids,
/// not handles, so a counterparty is named only when a future server
/// sends one; an id is never shown as a person.
struct MoneyActivityRow: Identifiable, Equatable, Sendable {
    enum Direction: Equatable, Sendable { case sent, received }
    let tip: Tip
    let direction: Direction

    var id: String { "\(direction)-\(tip.tipId)" }

    var title: String {
        if let name = tip.counterpartyDisplayName, !name.isEmpty {
            return direction == .sent ? "Tip to \(name)" : "Tip from \(name)"
        }
        return direction == .sent ? "Tip sent" : "Tip received"
    }

    var subtitle: String {
        var parts = [MoneyGate.activityLabel(serverStatus: tip.status, received: direction == .received)]
        if let date = SettingsISODate.parse(tip.createdAt) {
            parts.append(date.formatted(date: .abbreviated, time: .shortened))
        }
        return parts.joined(separator: " · ")
    }

    var formattedAmount: String {
        let amount = SettingsMoney.format(minor: tip.amountMinor, currency: tip.currency)
        return direction == .sent ? "−\(amount)" : "+\(amount)"
    }
}

/// A receipt: exactly what the server sent, with the fee lines only
/// when the server sent them. Nothing is recomputed on the client.
struct MoneyReceiptView: View {
    let row: MoneyActivityRow
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text(row.title)
                    .font(.title3.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Text(MoneyGate.activityLabel(serverStatus: row.tip.status, received: row.direction == .received))
                    .font(.subheadline.weight(.semibold))
                Text(MoneyGate.activityDetail(serverStatus: row.tip.status))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let handle = row.tip.counterpartyHandle, !handle.isEmpty {
                    Text("@\(handle)").font(.subheadline).foregroundStyle(.secondary)
                }
                if let date = SettingsISODate.parse(row.tip.createdAt) {
                    Text(date.formatted(date: .complete, time: .shortened))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Divider()
                line("Tip", minor: row.tip.amountMinor)
                if let fee = row.tip.providerFeeMinor {
                    line("Card and provider fees", minor: fee)
                }
                if let fee = row.tip.modulaFeeMinor {
                    line("modula fee", minor: fee)
                }
                if let total = row.tip.totalPaidMinor {
                    line("Total paid", minor: total)
                }
                if let received = row.tip.amountReceivedMinor {
                    line("Amount received", minor: received)
                }
                if row.tip.providerFeeMinor == nil && row.tip.totalPaidMinor == nil {
                    Text("The server didn't send a fee breakdown for this tip, so none is invented here.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let reference = row.tip.providerReference, !reference.isEmpty {
                    Divider()
                    Text("Payments provider reference")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(reference).font(.footnote.monospaced()).textSelection(.enabled)
                    Text("Quote this reference if you need help with this tip.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Button("Done") { dismiss() }
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .padding(20)
        }
        .accessibilityIdentifier("money.receipt")
    }

    private func line(_ label: String, minor: Int) -> some View {
        HStack(spacing: 12) {
            Text(label)
            Spacer(minLength: 8)
            Text(SettingsMoney.format(minor: minor, currency: row.tip.currency))
                .monospacedDigit()
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Tip entries (posts, comments, identity)

/// The accessible Tip button, the primary path on a post or an identity.
/// It gates itself: absent for a normal user today (no money capability
/// and no per-creator eligibility probe), marked not working in a
/// developer build, and it never claims a creator can receive tips from
/// the viewer's own status.
struct MoneyTipButton: View {
    let recipient: MoneyTipRecipient
    /// Post rows sit in a glass row of their own; identity actions are a
    /// bordered button beside their neighbours.
    var style: Style = .identity
    enum Style { case identity, post }

    @Environment(AppEnvironment.self) private var app
    @State private var status: MonetisationStatus?
    @State private var fetchedAt: Date?
    @State private var showsSheet = false

    private var visibility: MoneyVisibility {
        MoneyGate.tipEntry(
            status: status, fetchedAt: fetchedAt, recipient: .unknown,
            developerMode: SettingsEligibility.currentDeveloperMode)
    }

    var body: some View {
        ZStack {
            MoneyGateTaskAnchor()
            if visibility.isVisible {
                button
            }
        }
        .task(id: moneyIdentityKey(app)) {
            status = nil; fetchedAt = nil
            (status, fetchedAt) = await loadMoneyStatus(app)
        }
        .sheet(isPresented: $showsSheet) {
            ModulaSheet(sizing: .form) {
                MoneyTipSheetHost(recipient: recipient)
            }
            .modulaSheetStyle()
        }
    }

    @ViewBuilder
    private var button: some View {
        let preview = visibility == .developerPreview
        switch style {
        case .identity:
            Button {
                showsSheet = true
                HapticEngine.shared.play(.selection)
            } label: {
                Label(preview ? "Tip (developer preview)" : "Tip", systemImage: "heart")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 44)
            }
            .buttonStyle(.bordered)
            .accessibilityLabel("Tip \(recipient.displayName)")
            .accessibilityHint(preview ? "Developer preview. Payments aren't connected yet." : "")
            .accessibilityIdentifier("money.tip.identity")
        case .post:
            Button {
                showsSheet = true
                HapticEngine.shared.play(.selection)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "heart")
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Tip \(recipient.displayName)")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                        if preview {
                            Text("Developer preview — not working")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 52)
                .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .modulaGlass(in: RoundedRectangle(cornerRadius: 18, style: .continuous), interactive: true)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Tip \(recipient.displayName)")
            .accessibilityHint(preview ? "Developer preview. Payments aren't connected yet." : "")
            .accessibilityIdentifier("money.tip.post")
        }
    }
}

/// The same entry inside a comment menu, where the host owns the sheet
/// so dismissing the menu cannot take the sheet with it.
struct MoneyTipMenuButton: View {
    let recipient: MoneyTipRecipient
    let action: () -> Void

    @Environment(AppEnvironment.self) private var app
    @State private var status: MonetisationStatus?
    @State private var fetchedAt: Date?

    private var visibility: MoneyVisibility {
        MoneyGate.tipEntry(
            status: status, fetchedAt: fetchedAt, recipient: .unknown,
            developerMode: SettingsEligibility.currentDeveloperMode)
    }

    var body: some View {
        Group {
            MoneyGateTaskAnchor()
            if visibility.isVisible {
                Button(action: action) {
                    Label(
                        visibility == .developerPreview
                            ? "Tip \(recipient.displayName) (developer preview)"
                            : "Tip \(recipient.displayName)",
                        systemImage: "heart")
                }
                .accessibilityIdentifier("money.tip.comment")
            }
        }
        .task(id: moneyIdentityKey(app)) {
            status = nil; fetchedAt = nil
            (status, fetchedAt) = await loadMoneyStatus(app)
        }
    }
}

/// Sheet host for surfaces whose menu cannot own the sheet (comments).
/// It re-asks the gate rather than trusting the menu that opened it.
struct MoneyTipSheetHost: View {
    let recipient: MoneyTipRecipient
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var status: MonetisationStatus?
    @State private var fetchedAt: Date?
    @State private var loaded = false

    private var visibility: MoneyVisibility {
        MoneyGate.tipEntry(
            status: status, fetchedAt: fetchedAt, recipient: .unknown,
            developerMode: SettingsEligibility.currentDeveloperMode)
    }

    var body: some View {
        Group {
            if visibility.isVisible {
                MoneyTipSheet(recipient: recipient, visibility: visibility, status: status)
            } else if loaded {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Money isn't available.")
                        .font(.headline)
                    Button("Done") { dismiss() }
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .padding(20)
            } else {
                ProgressView().padding(20)
            }
        }
        .task(id: moneyIdentityKey(app)) {
            loaded = false; status = nil; fetchedAt = nil
            (status, fetchedAt) = await loadMoneyStatus(app)
            loaded = true
        }
    }
}

// MARK: - The tip sheet

/// One deliberate confirm for every tip, and no shortcut past it. Who,
/// what, the maths, then confirm -- with the maths only ever from a
/// server quote. No quote endpoint exists today, so the lines say so,
/// amounts are absent rather than invented, and confirm is disabled
/// with its reason visible. Nothing in this sheet can charge anyone.
struct MoneyTipSheet: View {
    let recipient: MoneyTipRecipient
    let visibility: MoneyVisibility
    let status: MonetisationStatus?
    /// Always nil in this build: there is no quote endpoint to fetch one
    /// from. The parameter keeps the confirm rule real rather than
    /// hypothetical when that slice lands.
    var quote: MoneyTipQuote? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var selectedPresetMinor: Int?
    @State private var note = ""

    private var money: MoneyServerCapability? { status?.money }
    private var currency: String { money?.tipCurrency ?? "" }
    private var canConfirm: Bool {
        MoneyGate.canConfirm(visibility: visibility, quote: quote)
    }

    var body: some View {
        if visibility == .hidden {
            EmptyView()
        } else {
            sheet
        }
    }

    private var sheet: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if visibility == .developerPreview {
                    MoneyDeveloperBanner()
                }
                who
                Text("A tip is a gift. It doesn't unlock anything, and modula takes 0% of it.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                amounts
                Divider()
                maths
                noteField
                Text("Only \(recipient.displayName) will see this tip. It won't appear on your identity.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                confirm
                Button("Cancel") { dismiss() }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .accessibilityIdentifier("money.tip.cancel")
                Text("18+ only. Tips usually can't be taken back.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            .padding(20)
        }
        .accessibilityIdentifier("money.tip.sheet")
    }

    private var who: some View {
        HStack(spacing: 12) {
            ModulaAvatar(
                initials: recipient.initials, url: recipient.avatarURL,
                size: 52, name: recipient.displayName)
            VStack(alignment: .leading, spacing: 2) {
                Text("Tip \(recipient.displayName)")
                    .font(.title3.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Text(whoDetail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let line = recipient.context.line {
                    Text(line).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private var whoDetail: String {
        var parts = ["@\(recipient.handle)"]
        if let kind = recipient.identityKindLabel { parts.append(kind) }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var amounts: some View {
        // No amount in a preview, even if a future server sends limits
        // before the rest of the contract: the banner says none is real.
        let presets = visibility == .live ? (money?.usablePresetsMinor ?? []) : []
        if presets.isEmpty || currency.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("Amount").font(.subheadline.weight(.semibold))
                Text("Amounts and limits come from the server and haven't been sent yet, so there is nothing to choose. No example amount is shown in their place.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text("Amount").font(.subheadline.weight(.semibold))
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 76))], spacing: 10) {
                    ForEach(presets, id: \.self) { minor in
                        Button {
                            selectedPresetMinor = minor
                            HapticEngine.shared.play(.selection)
                        } label: {
                            Text(SettingsMoney.format(minor: minor, currency: currency))
                                .monospacedDigit()
                                .fontWeight(selectedPresetMinor == minor ? .bold : .regular)
                                .underline(selectedPresetMinor == minor)
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selectedPresetMinor == minor ? .isSelected : [])
                        .accessibilityIdentifier("money.tip.amount.\(minor)")
                    }
                }
                if let minimum = money?.tipMinimumMinor, let maximum = money?.tipMaximumMinor {
                    Text("Between \(SettingsMoney.format(minor: minimum, currency: currency)) and \(SettingsMoney.format(minor: maximum, currency: currency)) at once.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private var maths: some View {
        if let quote, quote.isUsable() {
            VStack(spacing: 0) {
                quoteLine("Tip", minor: quote.tipMinor, currency: quote.currency)
                quoteLine("Card and provider fees", minor: quote.providerFeeMinor, currency: quote.currency)
                quoteLine("modula fee", minor: quote.modulaFeeMinor, currency: quote.currency)
                Divider()
                quoteLine("You pay", minor: quote.totalPaidMinor, currency: quote.currency, emphasised: true)
                quoteLine("\(recipient.displayName) receives", minor: quote.amountReceivedMinor, currency: quote.currency, emphasised: true)
            }
        } else {
            VStack(alignment: .leading, spacing: 0) {
                unquotedLine("Tip")
                unquotedLine("Card and provider fees")
                unquotedLine("modula fee (0%)")
                Divider()
                unquotedLine("You pay")
                unquotedLine("\(recipient.displayName) receives")
                Text("These figures only ever come from a server quote, exact for that tip. There is no quote yet, so no fee is estimated on this phone.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)
            }
        }
    }

    private func quoteLine(
        _ label: String, minor: Int, currency: String, emphasised: Bool = false
    ) -> some View {
        HStack(spacing: 12) {
            Text(label).fontWeight(emphasised ? .semibold : .regular)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Text(SettingsMoney.format(minor: minor, currency: currency))
                .monospacedDigit()
                .fontWeight(emphasised ? .semibold : .regular)
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
    }

    private func unquotedLine(_ label: String) -> some View {
        HStack(spacing: 12) {
            Text(label).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Text("Not quoted yet").foregroundStyle(.secondary)
        }
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
    }

    private var noteField: some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField("Add a private note (optional)", text: $note, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(1...3)
                .disabled(visibility != .live)
                .accessibilityIdentifier("money.tip.note")
            Text("Only \(recipient.displayName) sees this.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var confirm: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                // Unreachable in this build: confirm needs a live server
                // quote and no quote endpoint exists. The payment moment
                // itself will be the provider's native sheet, never a
                // hand-rolled card form, in the slice that adds the quote.
            } label: {
                Text(confirmTitle)
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 20)
                    .padding(.vertical, 14)
                    .frame(maxWidth: .infinity, minHeight: 52)
                    .contentShape(Capsule())
            }
            .modulaPrimaryCTA()
            .disabled(!canConfirm)
            .accessibilityIdentifier("money.tip.confirm")
            if !canConfirm {
                Text(visibility == .live
                     ? "A server quote isn't available in this build yet, so this tip can't be confirmed."
                     : "Payments aren't connected yet, so this tip can't be sent.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("money.tip.confirmReason")
            }
        }
    }

    private var confirmTitle: String {
        guard canConfirm, let quote else { return "Confirm tip" }
        return "Tip \(SettingsMoney.format(minor: quote.totalPaidMinor, currency: quote.currency))"
    }
}
