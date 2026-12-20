import SwiftUI
import StripePaymentSheet
import StripePayments

// MARK: - Creator monetisation sheets (P2)
//
// Subscribe / tip / gift sheets. Hosts present them inside
// `ModulaSheet(sizing: .form) { ... }.modulaSheetStyle()`, as ProfileView
// and PostDetailView do. Every send is idempotency-keyed on the server
// side: each sheet holds one stable key per logical action in @State and
// rotates it whenever the action changes (tier, amount, message, gift,
// quantity), so a tap-again retry after a lost response reuses the same
// key instead of charging twice. When the server answers with a Stripe
// clientSecret, the payment is collected with the Stripe SDK
// (`StripePaymentPresenter`). Neither Stripe's `.completed` nor a null
// clientSecret is success (audit 17): the server row starts
// pending_payment and its webhook settles it, so every sheet refetches
// the row and shows success only on an explicitly confirmed status.
// Unconfirmed stays "submitted, not yet confirmed" with the pay button
// held, so nobody is invited to pay twice. Each send also re-checks
// `canAcceptPayments`, so a sheet reached from stale state cannot write
// while monetisation is off.

/// Presents the Stripe PaymentSheet for a server-issued clientSecret.
/// The publishable key comes from the server status (`GET
/// /v1/creator/monetisation`): the SDK needs it to confirm the payment,
/// and the server is the only place that knows which environment the app
/// is talking to. While the server does not send a key, `present` returns
/// false and the caller says so plainly instead of opening a sheet that
/// cannot complete.
@MainActor @Observable
final class StripePaymentPresenter {
    var paymentSheet: PaymentSheet?
    var isPresented = false

    /// Returns true when the sheet was presented. Returns false when the
    /// server has not sent a publishable key yet. Throws on transport
    /// failures loading the status.
    func present(clientSecret: String, service: MonetisationService) async throws -> Bool {
        let status = try await service.status()
        guard let key = status.publishableKey, !key.isEmpty else { return false }
        STPAPIClient.shared.publishableKey = key
        var configuration = PaymentSheet.Configuration()
        configuration.merchantDisplayName = "modula"
        configuration.returnURL = "modula://stripe-redirect"
        paymentSheet = PaymentSheet(paymentIntentClientSecret: clientSecret, configuration: configuration)
        isPresented = true
        return true
    }
}

/// Applies Stripe's `.paymentSheet` modifier only once the presenter holds
/// a sheet. `StripePaymentPresenter.paymentSheet` is nil until `present`
/// builds one from a server-issued clientSecret, and the Stripe modifier
/// takes a non-optional `PaymentSheet`, so the plain call does not compile.
/// The view re-renders when the presenter sets the sheet (it is
/// `@Observable`), so the modifier attaches before `isPresented` flips true.
private extension View {
    @ViewBuilder
    func monetisationPaymentSheet(
        isPresented: Binding<Bool>,
        presenter: StripePaymentPresenter,
        onResult: @escaping (PaymentSheetResult) -> Void
    ) -> some View {
        if let sheet = presenter.paymentSheet {
            self.paymentSheet(isPresented: isPresented, paymentSheet: sheet, onCompletion: onResult)
        } else {
            self
        }
    }
}

/// Subscribe to a creator's monthly tier. Tiers are fixed server config:
/// the host passes the tiers from the creator status, plus the viewer's
/// current subscription to this creator (if any).
struct SubscribeSheet: View {
    let handle: String
    let displayName: String
    let tiers: [CreatorSubscriptionTier]
    let viewerSubscription: CreatorSubscription?
    let currency: String
    /// Called after a subscription completes or is cancelled, so the host
    /// can refresh.
    var onSubscribed: () -> Void = {}

    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var paymentPresenter = StripePaymentPresenter()
    @State private var selectedTierId: String?
    @State private var isBusy = false
    @State private var error: String?
    @State private var confirmsCancel = false
    /// Created row awaiting server settlement. While set, the pay button
    /// stays held: the money may already have moved.
    @State private var pendingSubscriptionId: String?
    @State private var notice: String?
    /// Stable idempotency key for this subscribe action. Rotated whenever
    /// the selected tier changes, so a retry after a failed attempt with
    /// a different tier never replays the first tier's charge.
    @State private var idempotencyKey = UUID().uuidString

    private var service: MonetisationService { MonetisationService(client: app.client) }
    private var selectedTier: CreatorSubscriptionTier? {
        tiers.first { $0.id == selectedTierId }
    }
    private var currentTier: CreatorSubscriptionTier? {
        guard let viewerSubscription else { return nil }
        return tiers.first { $0.id == viewerSubscription.tierId }
    }
    private var selectedIsCurrent: Bool {
        guard let selectedTier, let viewerSubscription else { return false }
        return selectedTier.id == viewerSubscription.tierId && viewerSubscription.isLive
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Subscribe to \(displayName)")
                .font(.title3.weight(.semibold))
            Text("A monthly subscription supports \(displayName) directly. Cancel anytime; access runs to the end of the paid month.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if let viewerSubscription, let currentTier {
                currentSubscriptionRow(viewerSubscription, tier: currentTier)
            }
            if tiers.isEmpty {
                ContentUnavailableView(
                    "No tiers yet",
                    systemImage: "star.slash",
                    description: Text("Subscription tiers aren't available right now.")
                )
            } else {
                ForEach(tiers) { tier in
                    tierRow(tier)
                }
            }
            if let error {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
            if let notice {
                Text(notice)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if pendingSubscriptionId != nil, !isBusy {
                Button("Check again") { Task { await confirmSubscription() } }
                    .accessibilityIdentifier("monetisation.subscribe.checkAgain")
            }
            Button {
                Task { await subscribe() }
            } label: {
                if isBusy {
                    ProgressView().tint(Color.modulaOnPrimary)
                } else {
                    Text(subscribeLabel)
                }
            }
            .modulaPrimaryCTA()
            .disabled(selectedTier == nil || selectedIsCurrent || isBusy || pendingSubscriptionId != nil)
            .frame(maxWidth: .infinity)
            .accessibilityIdentifier("monetisation.subscribe.confirm")
            Text("Payments are handled securely by Modula's payment provider. Prices include any fees the provider charges at checkout.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding()
        .onAppear {
            if selectedTierId == nil {
                selectedTierId = viewerSubscription?.tierId ?? tiers.first?.id
            }
        }
        .onChange(of: selectedTierId) { _, _ in
            idempotencyKey = UUID().uuidString
        }
        .confirmationDialog("Cancel your subscription?", isPresented: $confirmsCancel, titleVisibility: .visible) {
            Button("Cancel subscription", role: .destructive) {
                Task { await cancel() }
            }
            Button("Keep it", role: .cancel) {}
        } message: {
            Text("You'll keep access until the end of the paid month.")
        }
        .monetisationPaymentSheet(isPresented: $paymentPresenter.isPresented, presenter: paymentPresenter) { result in
            finishPayment(result)
        }
    }

    private var subscribeLabel: String {
        guard let tier = selectedTier else { return "Subscribe" }
        if selectedIsCurrent, let viewerSubscription {
            return viewerSubscription.currentSubscriptionButtonLabel
        }
        return "Subscribe for \(tier.formattedPrice) a month"
    }

    @ViewBuilder
    private func currentSubscriptionRow(_ current: CreatorSubscription, tier: CreatorSubscriptionTier) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(
                current.status == "active" ? "You're subscribed to \(tier.name)" : "\(current.viewerStatusLabel) — \(tier.name)",
                systemImage: current.status == "active" ? "checkmark.seal.fill" : "clock"
            )
                .font(.subheadline.weight(.semibold))
            HStack {
                Text("\(tier.formattedPrice) a month")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if let renews = current.renewsDate {
                    Text("· renews \(renews.formatted(date: .abbreviated, time: .omitted))")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel", role: .destructive) { confirmsCancel = true }
                    .font(.subheadline)
            }
        }
        .padding()
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
        .accessibilityIdentifier("monetisation.subscribe.current")
    }

    private func tierRow(_ tier: CreatorSubscriptionTier) -> some View {
        Button {
            selectedTierId = tier.id
            HapticEngine.shared.play(.selection)
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: selectedTierId == tier.id ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selectedTierId == tier.id ? Color.accentColor : .secondary)
                    .font(.title3)
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(tier.name).font(.headline)
                        Spacer()
                        Text("\(tier.formattedPrice) / month")
                            .font(.subheadline.weight(.semibold))
                            .monospacedDigit()
                    }
                    if !tier.perks.isEmpty {
                        ForEach(tier.perks, id: \.self) { perk in
                            Label(perk, systemImage: "checkmark")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .padding()
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .stroke(selectedTierId == tier.id ? Color.accentColor : Color.primary.opacity(0.15), lineWidth: 1)
        )
        .accessibilityIdentifier("monetisation.tier.\(tier.id)")
    }

    private func subscribe() async {
        guard let tier = selectedTier, !isBusy else { return }
        guard app.auth.isSignedIn else {
            error = "Sign in to subscribe."
            return
        }
        isBusy = true
        error = nil
        notice = nil
        do {
            guard MoneyGate.legacyPaymentSheetsMayPay, try await service.status().canAcceptPayments else {
                error = "Subscriptions aren't live yet. Try again once creator monetisation is switched on."
                isBusy = false
                return
            }
            let payment = try await service.subscribe(creatorHandle: handle, tierId: tier.id, idempotencyKey: idempotencyKey)
            pendingSubscriptionId = payment.subscription.subscriptionId
            if payment.needsConfirmation, let clientSecret = payment.clientSecret {
                // Hand off to the PaymentSheet; its result only says the
                // payment was submitted, then the server row is refetched.
                let presented = try await paymentPresenter.present(clientSecret: clientSecret, service: service)
                if !presented {
                    error = "Payments can't be completed yet — Modula hasn't sent the payment key to the app. Try again once creator monetisation is fully switched on."
                    pendingSubscriptionId = nil
                    isBusy = false
                }
                return
            }
            // Null secret: not success. Only the refetched row can say so.
            await confirmSubscription()
        } catch {
            // Nothing was submitted (create or presenter threw); the same
            // idempotency key makes a retry safe.
            pendingSubscriptionId = nil
            if MonetisationAvailability.isNotLive(error) {
                self.error = "Subscriptions aren't live yet. Try again once creator monetisation is switched on."
            } else {
                self.error = SettingsRemoteError.message(error, fallback: "Couldn't subscribe. Try again.")
            }
            isBusy = false
        }
    }

    private func finishPayment(_ result: PaymentSheetResult) {
        switch result {
        case .completed:
            Task { await confirmSubscription() }
        case .canceled:
            error = "Payment wasn't completed — your subscription wasn't started."
            pendingSubscriptionId = nil
            isBusy = false
        case .failed(let failure):
            error = SettingsRemoteError.message(failure, fallback: "Payment couldn't be completed. Try again.")
            pendingSubscriptionId = nil
            isBusy = false
        }
    }

    /// Success only when the refetched server row is active.
    private func confirmSubscription() async {
        guard let pendingSubscriptionId else { isBusy = false; return }
        isBusy = true
        error = nil
        let result = await MonetisationSettlementPoller.poll {
            try await service.subscriptionConfirmation(subscriptionId: pendingSubscriptionId)
        }
        switch result {
        case .confirmed:
            self.pendingSubscriptionId = nil
            notice = nil
            finishSubscribed()
        case .pending:
            notice = "Payment submitted — Modula hasn't confirmed your subscription yet. Don't pay again; check again in a moment."
            isBusy = false
        case .failed:
            self.pendingSubscriptionId = nil
            notice = nil
            error = "Modula reports this subscription payment didn't go through."
            isBusy = false
        }
    }

    private func finishSubscribed() {
        app.navigation.flash("Subscribed to \(displayName)", symbol: "star.fill")
        onSubscribed()
        isBusy = false
        dismiss()
    }

    private func cancel() async {
        guard let viewerSubscription, !isBusy else { return }
        isBusy = true
        error = nil
        do {
            let updated = try await service.cancelSubscription(subscriptionId: viewerSubscription.subscriptionId)
            guard updated.status == "cancelling" || updated.status == "cancelled" else {
                error = "Modula hasn't confirmed the cancellation. Try again."
                isBusy = false
                return
            }
            app.navigation.flash("Subscription cancelled", symbol: "star.slash")
            onSubscribed()
            dismiss()
        } catch {
            self.error = SettingsRemoteError.message(error, fallback: "Couldn't cancel. Try again.")
        }
        isBusy = false
    }
}

/// One-time tip to a creator.
struct TipSheet: View {
    let handle: String
    let displayName: String
    let currency: String
    var onSent: () -> Void = {}

    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var paymentPresenter = StripePaymentPresenter()
    @State private var selectedAmountMinor: Int? = 500
    @State private var customAmount = ""
    @State private var message = ""
    @State private var isBusy = false
    @State private var isSent = false
    @State private var error: String?
    /// Created row awaiting server settlement; pay button held while set.
    @State private var pendingTipId: String?
    @State private var notice: String?
    /// Stable idempotency key for this tip action. Rotated whenever the
    /// amount or message changes, so a retry after a failed attempt with
    /// a different amount never replays the first tip's charge.
    @State private var idempotencyKey = UUID().uuidString

    private var service: MonetisationService { MonetisationService(client: app.client) }
    private let presetsMinor = [100, 300, 500, 1000]

    private var amountMinor: Int? {
        if !customAmount.isEmpty {
            let cleaned = customAmount.replacingOccurrences(of: ",", with: ".")
            guard let major = Decimal(string: cleaned), major > 0 else { return nil }
            var rounded = Decimal()
            var value = major * 100
            NSDecimalRound(&rounded, &value, 0, .plain)
            return (rounded as NSDecimalNumber).intValue
        }
        return selectedAmountMinor
    }

    private var isBelowMinimum: Bool {
        guard let amount = amountMinor else { return false }
        return !MonetisationTipRules.isValidAmount(amount)
    }

    private var canSend: Bool {
        guard let amount = amountMinor else { return false }
        return MonetisationTipRules.isValidAmount(amount) && !isBusy && pendingTipId == nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Send a tip to \(displayName)")
                .font(.title3.weight(.semibold))
            if isSent {
                ContentUnavailableView(
                    "Tip sent",
                    systemImage: "heart.fill",
                    description: Text("Thank you — \(displayName) will see your tip and your message.")
                )
            } else {
                Text("A one-time tip. The creator receives the full amount; Modula takes nothing from tips.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 72))], spacing: 10) {
                    ForEach(presetsMinor, id: \.self) { minor in
                        Button {
                            selectedAmountMinor = minor
                            customAmount = ""
                            HapticEngine.shared.play(.selection)
                        } label: {
                            Text(SettingsMoney.format(minor: minor, currency: currency))
                                .font(.subheadline.weight(.semibold))
                                .monospacedDigit()
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                        }
                        .buttonStyle(.bordered)
                        .tint(selectedAmountMinor == minor && customAmount.isEmpty ? .accentColor : .secondary)
                        .accessibilityIdentifier("monetisation.tip.amount.\(minor)")
                    }
                }
                HStack {
                    TextField("Custom amount", text: $customAmount)
                        .keyboardType(.decimalPad)
                        .textFieldStyle(.roundedBorder)
                        .onChange(of: customAmount) { _, _ in selectedAmountMinor = nil }
                    Text(currency)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                if isBelowMinimum {
                    Text("Minimum tip is \(SettingsMoney.format(minor: MonetisationTipRules.minimumMinor, currency: currency)).")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
                TextField("Add a message (optional)", text: $message, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1...3)
                if let error {
                    Text(error).font(.footnote).foregroundStyle(.red)
                }
                if let notice {
                    Text(notice).font(.footnote).foregroundStyle(.secondary)
                }
                if pendingTipId != nil, !isBusy {
                    Button("Check again") { Task { await confirmTip() } }
                        .accessibilityIdentifier("monetisation.tip.checkAgain")
                }
                Button {
                    Task { await send() }
                } label: {
                    if isBusy {
                        ProgressView().tint(Color.modulaOnPrimary)
                    } else {
                        Text(sendLabel)
                    }
                }
                .modulaPrimaryCTA()
                .disabled(!canSend)
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("monetisation.tip.confirm")
            }
        }
        .padding()
        .onChange(of: selectedAmountMinor) { _, _ in idempotencyKey = UUID().uuidString }
        .onChange(of: customAmount) { _, _ in idempotencyKey = UUID().uuidString }
        .onChange(of: message) { _, _ in idempotencyKey = UUID().uuidString }
        .monetisationPaymentSheet(isPresented: $paymentPresenter.isPresented, presenter: paymentPresenter) { result in
            finishPayment(result)
        }
    }

    private var sendLabel: String {
        guard let amount = amountMinor else { return "Send tip" }
        return "Send \(SettingsMoney.format(minor: amount, currency: currency))"
    }

    private func send() async {
        guard let amount = amountMinor, MonetisationTipRules.isValidAmount(amount), !isBusy else { return }
        guard app.auth.isSignedIn else {
            error = "Sign in to send a tip."
            return
        }
        isBusy = true
        error = nil
        notice = nil
        do {
            guard MoneyGate.legacyPaymentSheetsMayPay, try await service.status().canAcceptPayments else {
                error = "Tips aren't live yet. Try again once creator monetisation is switched on."
                isBusy = false
                return
            }
            let payment = try await service.sendTip(
                creatorHandle: handle,
                amountMinor: amount,
                currency: currency,
                message: message.trimmingCharacters(in: .whitespacesAndNewlines),
                idempotencyKey: idempotencyKey
            )
            pendingTipId = payment.tip.tipId
            if payment.needsConfirmation, let clientSecret = payment.clientSecret {
                // Hand off to the PaymentSheet; its result only says the
                // payment was submitted, then the server row is refetched.
                let presented = try await paymentPresenter.present(clientSecret: clientSecret, service: service)
                if !presented {
                    error = "Payments can't be completed yet — Modula hasn't sent the payment key to the app. Try again once creator monetisation is fully switched on."
                    pendingTipId = nil
                    isBusy = false
                }
                return
            }
            // Null secret: not success. Only the refetched row can say so.
            await confirmTip()
        } catch {
            // Nothing was submitted (create or presenter threw); the same
            // idempotency key makes a retry safe.
            pendingTipId = nil
            if MonetisationAvailability.isNotLive(error) {
                self.error = "Tips aren't live yet. Try again once creator monetisation is switched on."
            } else {
                self.error = SettingsRemoteError.message(error, fallback: "Couldn't send the tip. Try again.")
            }
            isBusy = false
        }
    }

    private func finishPayment(_ result: PaymentSheetResult) {
        switch result {
        case .completed:
            Task { await confirmTip() }
        case .canceled:
            error = "Payment wasn't completed — your tip wasn't sent."
            pendingTipId = nil
            isBusy = false
        case .failed(let failure):
            error = SettingsRemoteError.message(failure, fallback: "Payment couldn't be completed. Try again.")
            pendingTipId = nil
            isBusy = false
        }
    }

    /// Success only when the refetched server row is settled.
    private func confirmTip() async {
        guard let pendingTipId else { isBusy = false; return }
        isBusy = true
        error = nil
        let result = await MonetisationSettlementPoller.poll {
            try await service.tipConfirmation(tipId: pendingTipId)
        }
        switch result {
        case .confirmed:
            self.pendingTipId = nil
            notice = nil
            finishSent()
        case .pending:
            notice = "Payment submitted — Modula hasn't confirmed your tip yet. Don't pay again; check again in a moment."
            isBusy = false
        case .failed:
            self.pendingTipId = nil
            notice = nil
            error = "Modula reports this tip payment didn't go through."
            isBusy = false
        }
    }

    private func finishSent() {
        isSent = true
        HapticEngine.shared.play(.lightImpact)
        onSent()
        isBusy = false
    }
}

/// Where a gift is being sent from. The post case is wired into
/// PostDetailView; the live case is the entry point for the P1 live
/// viewer (the local preview in LiveViews never sends real money).
enum GiftSendTarget: Equatable {
    case post(postId: String, authorHandle: String, authorDisplayName: String)
    case live(streamId: String, hostHandle: String, hostDisplayName: String)
}

/// Pick a catalogue gift and send it. Used for gifts on posts and, by the
/// P1 live viewer, for gifts on live streams.
struct GiftPickerSheet: View {
    let target: GiftSendTarget
    var onSent: () -> Void = {}

    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var paymentPresenter = StripePaymentPresenter()
    @State private var items: [GiftCatalogueItem]?
    @State private var selectedGiftId: String?
    @State private var quantity = 1
    @State private var isBusy = false
    @State private var isSent = false
    @State private var error: String?
    @State private var notLive = false
    /// Created row awaiting server settlement; pay button held while set.
    @State private var pendingGiftId: String?
    @State private var notice: String?
    /// Stable idempotency key for this gift action. Rotated whenever the
    /// selected gift or quantity changes, so a retry after a failed
    /// attempt with a different gift never replays the first gift's
    /// charge.
    @State private var idempotencyKey = UUID().uuidString

    private var service: MonetisationService { MonetisationService(client: app.client) }
    private var selectedGift: GiftCatalogueItem? { items?.first { $0.giftId == selectedGiftId } }

    private var recipientName: String {
        switch target {
        case .post(_, _, let name): name
        case .live(_, _, let name): name
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Send a gift to \(recipientName)")
                .font(.title3.weight(.semibold))
            if isSent {
                ContentUnavailableView(
                    "Gift sent",
                    systemImage: "gift.fill",
                    description: Text("\(recipientName) will see your gift.")
                )
            } else if notLive {
                ContentUnavailableView(
                    "Gifts aren't live yet",
                    systemImage: "gift",
                    description: Text("Gifts arrive with creator monetisation. Check back once it's switched on.")
                )
            } else if let items {
                if items.isEmpty {
                    ContentUnavailableView(
                        "No gifts yet",
                        systemImage: "gift",
                        description: Text("There are no gifts in the catalogue yet.")
                    )
                } else {
                    Text("Gifts are charged to your payment method. The creator receives their share after the platform fee.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 88))], spacing: 12) {
                        ForEach(items) { gift in
                            giftCell(gift)
                        }
                    }
                    if let gift = selectedGift {
                        Stepper("Quantity: \(quantity)", value: $quantity, in: 1...10)
                        if let error {
                            Text(error).font(.footnote).foregroundStyle(.red)
                        }
                        if let notice {
                            Text(notice).font(.footnote).foregroundStyle(.secondary)
                        }
                        if pendingGiftId != nil, !isBusy, case .post = target {
                            Button("Check again") { Task { await confirmGift() } }
                                .accessibilityIdentifier("monetisation.gift.checkAgain")
                        }
                        Button {
                            Task { await send(gift) }
                        } label: {
                            if isBusy {
                                ProgressView().tint(Color.modulaOnPrimary)
                            } else {
                                Text("Send \(quantity == 1 ? "gift" : "\(quantity) gifts") · \(SettingsMoney.format(minor: gift.priceMinor * quantity, currency: gift.currency))")
                            }
                        }
                        .modulaPrimaryCTA()
                        .disabled(isBusy || pendingGiftId != nil)
                        .frame(maxWidth: .infinity)
                        .accessibilityIdentifier("monetisation.gift.confirm")
                    }
                }
            } else if let error {
                ContentUnavailableView(
                    "Couldn't load gifts",
                    systemImage: "gift",
                    description: Text(error)
                )
            } else {
                ProgressView().frame(maxWidth: .infinity, minHeight: 160)
            }
        }
        .padding()
        .task { await load() }
        .onChange(of: selectedGiftId) { _, _ in idempotencyKey = UUID().uuidString }
        .onChange(of: quantity) { _, _ in idempotencyKey = UUID().uuidString }
        .monetisationPaymentSheet(isPresented: $paymentPresenter.isPresented, presenter: paymentPresenter) { result in
            finishPayment(result)
        }
    }

    private func giftCell(_ gift: GiftCatalogueItem) -> some View {
        Button {
            selectedGiftId = gift.giftId
            HapticEngine.shared.play(.selection)
        } label: {
            VStack(spacing: 6) {
                Image(systemName: "gift")
                    .font(.title2)
                Text(gift.name)
                    .font(.footnote.weight(.semibold))
                    .lineLimit(1)
                Text(gift.formattedPrice)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .stroke(selectedGiftId == gift.giftId ? Color.accentColor : Color.primary.opacity(0.15), lineWidth: 1)
        )
        .accessibilityIdentifier("monetisation.gift.\(gift.giftId)")
    }

    private func load() async {
        do {
            guard MoneyGate.legacyPaymentSheetsMayPay, try await service.status().canAcceptPayments else {
                notLive = true
                return
            }
            let catalogue = try await service.giftCatalogue()
            items = catalogue
            selectedGiftId = catalogue.first?.giftId
        } catch {
            if MonetisationAvailability.isNotLive(error) {
                notLive = true
            } else {
                self.error = "Couldn't load gifts. Pull to try again."
            }
        }
    }

    private func send(_ gift: GiftCatalogueItem) async {
        guard !isBusy else { return }
        guard app.auth.isSignedIn else {
            error = "Sign in to send a gift."
            return
        }
        isBusy = true
        error = nil
        notice = nil
        do {
            guard MoneyGate.legacyPaymentSheetsMayPay, try await service.status().canAcceptPayments else {
                notLive = true
                isBusy = false
                return
            }
            let payment: GiftPayment
            switch target {
            case .post(let postId, _, _):
                payment = try await service.sendGift(postId: postId, giftId: gift.giftId, quantity: quantity, idempotencyKey: idempotencyKey)
            case .live(let streamId, _, _):
                payment = try await service.sendLiveGift(streamId: streamId, giftId: gift.giftId, quantity: quantity, idempotencyKey: idempotencyKey)
            }
            pendingGiftId = payment.gift.giftId
            if payment.needsConfirmation, let clientSecret = payment.clientSecret {
                // Hand off to the PaymentSheet; its result only says the
                // payment was submitted, then the server is refetched.
                let presented = try await paymentPresenter.present(clientSecret: clientSecret, service: service)
                if !presented {
                    error = "Payments can't be completed yet — Modula hasn't sent the payment key to the app. Try again once creator monetisation is fully switched on."
                    pendingGiftId = nil
                    isBusy = false
                }
                return
            }
            // Null secret: not success. Only a settlement refetch can say so.
            await confirmGift()
        } catch {
            // Nothing was submitted (create or presenter threw); the same
            // idempotency key makes a retry safe.
            pendingGiftId = nil
            if MonetisationAvailability.isNotLive(error) {
                notLive = true
            } else {
                self.error = SettingsRemoteError.message(error, fallback: "Couldn't send the gift. Try again.")
            }
            isBusy = false
        }
    }

    private func finishPayment(_ result: PaymentSheetResult) {
        switch result {
        case .completed:
            Task { await confirmGift() }
        case .canceled:
            error = "Payment wasn't completed — your gift wasn't sent."
            pendingGiftId = nil
            isBusy = false
        case .failed(let failure):
            error = SettingsRemoteError.message(failure, fallback: "Payment couldn't be completed. Try again.")
            pendingGiftId = nil
            isBusy = false
        }
    }

    /// A post gift is sent only once the server lists it as settled.
    /// There is no live-stream gift list route, so a live gift is never
    /// claimed as sent in-app today.
    private func confirmGift() async {
        guard let pendingGiftId else { isBusy = false; return }
        guard case .post(let postId, _, _) = target else {
            notice = "Payment submitted — Modula can't confirm live-stream gifts in the app yet, so this isn't shown as sent. Don't pay again."
            isBusy = false
            return
        }
        isBusy = true
        error = nil
        let result = await MonetisationSettlementPoller.poll {
            try await service.postGiftConfirmation(postId: postId, giftId: pendingGiftId)
        }
        switch result {
        case .confirmed:
            self.pendingGiftId = nil
            notice = nil
            finishSent()
        case .pending:
            notice = "Payment submitted — Modula hasn't confirmed your gift yet. Don't pay again; check again in a moment."
            isBusy = false
        case .failed:
            self.pendingGiftId = nil
            notice = nil
            error = "Modula reports this gift payment didn't go through."
            isBusy = false
        }
    }

    private func finishSent() {
        isSent = true
        HapticEngine.shared.play(.lightImpact)
        onSent()
        isBusy = false
    }
}

/// Which monetisation sheet a profile is presenting. The tiers and the
/// viewer's subscription come from the creator status and the viewer's own
/// subscriptions, loaded by the profile before presenting.
enum ProfileMonetisationSheet: Identifiable, Equatable {
    case subscribe(tiers: [CreatorSubscriptionTier], viewerSubscription: CreatorSubscription?, currency: String)
    case tip(currency: String)

    var id: String {
        switch self {
        case .subscribe: "subscribe"
        case .tip: "tip"
        }
    }
}
