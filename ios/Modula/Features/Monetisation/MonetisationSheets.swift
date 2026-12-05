import SwiftUI

// MARK: - Creator monetisation sheets (P2)
//
// Subscribe / tip / gift sheets. Hosts present them inside
// `ModulaSheet(sizing: .form) { ... }.modulaSheetStyle()`, as ProfileView
// and PostDetailView do. Every send is idempotency-keyed on the server
// side; a checkout URL opens in the in-app browser when the server asks
// for one. When the P2 routes are not live yet the sheet says so plainly
// instead of pretending the payment went through.

/// Subscribe to a creator's monthly tier.
struct SubscribeSheet: View {
    let handle: String
    let displayName: String
    let state: CreatorMonetisationState
    /// Called after a subscription completes, so the host can refresh.
    var onSubscribed: () -> Void = {}

    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var selectedTierId: String?
    @State private var isBusy = false
    @State private var error: String?
    @State private var confirmsCancel = false

    private var service: MonetisationService { MonetisationService(client: app.client) }
    private var selectedTier: CreatorSubscriptionTier? {
        state.activeTiers.first { $0.id == selectedTierId }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Subscribe to \(displayName)")
                .font(.title3.weight(.semibold))
            Text("A monthly subscription supports \(displayName) directly. Cancel anytime; access runs to the end of the paid month.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
            if let current = state.viewerSubscription {
                currentSubscriptionRow(current)
            }
            if state.activeTiers.isEmpty {
                ContentUnavailableView(
                    "No tiers yet",
                    systemImage: "star.slash",
                    description: Text("\(displayName) hasn't set up subscription tiers yet.")
                )
            } else {
                ForEach(state.activeTiers) { tier in
                    tierRow(tier)
                }
            }
            if let error {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
            Button {
                Task { await subscribe() }
            } label: {
                if isBusy {
                    ProgressView().tint(.white)
                } else {
                    Text(subscribeLabel)
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(selectedTier == nil || isBusy)
            .frame(maxWidth: .infinity)
            .accessibilityIdentifier("monetisation.subscribe.confirm")
            Text("Payments are handled securely by Modula's payment provider. Prices include any fees the provider charges at checkout.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding()
        .onAppear {
            if selectedTierId == nil {
                selectedTierId = state.viewerSubscription?.tierId ?? state.activeTiers.first?.id
            }
        }
        .confirmationDialog("Cancel your subscription?", isPresented: $confirmsCancel, titleVisibility: .visible) {
            Button("Cancel subscription", role: .destructive) {
                Task { await cancel() }
            }
            Button("Keep it", role: .cancel) {}
        } message: {
            Text("You'll keep access until the end of the paid month.")
        }
    }

    private var subscribeLabel: String {
        guard let tier = selectedTier else { return "Subscribe" }
        if state.viewerSubscription?.tierId == tier.id { return "You're subscribed" }
        return "Subscribe for \(tier.formattedPrice) a month"
    }

    @ViewBuilder
    private func currentSubscriptionRow(_ current: ViewerSubscription) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("You're subscribed to \(current.tierName)", systemImage: "checkmark.seal.fill")
                .font(.subheadline.weight(.semibold))
            HStack {
                Text("\(current.formattedPrice) a month")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if let renewsAt = current.renewsAt, let date = SettingsISODate.parse(renewsAt) {
                    Text("· renews \(date.formatted(date: .abbreviated, time: .omitted))")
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
                    if let description = tier.description, !description.isEmpty {
                        Text(description).font(.subheadline).foregroundStyle(.secondary)
                    }
                    if !tier.perks.isEmpty {
                        ForEach(tier.perks, id: \.self) { perk in
                            Label(perk, systemImage: "checkmark")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if let count = tier.subscriberCount {
                        Text("\(count) subscriber\(count == 1 ? "" : "s")")
                            .font(.caption)
                            .foregroundStyle(.secondary)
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
        do {
            let checkout = try await service.subscribe(handle: handle, tierId: tier.id)
            if let url = MonetisationCheckoutFlow.checkoutURL(checkout) {
                openURL(url)
                app.navigation.flash("Complete payment in the browser to finish subscribing", symbol: "creditcard")
                dismiss()
            } else {
                app.navigation.flash("Subscribed to \(displayName)", symbol: "star.fill")
                onSubscribed()
                dismiss()
            }
        } catch {
            if MonetisationAvailability.isNotLive(error) {
                self.error = "Subscriptions aren't live yet. Try again once creator monetisation is switched on."
            } else {
                self.error = SettingsRemoteError.message(error, fallback: "Couldn't subscribe. Try again.")
            }
        }
        isBusy = false
    }

    private func cancel() async {
        guard !isBusy else { return }
        isBusy = true
        error = nil
        do {
            try await service.cancelSubscription(handle: handle)
            app.navigation.flash("Subscription cancelled", symbol: "star.slash")
            onSubscribed()
            dismiss()
        } catch {
            self.error = SettingsRemoteError.message(error, fallback: "Couldn't cancel. Try again.")
        }
        isBusy = false
    }
}

/// One-time tip to a creator. `postId` is set when tipping from a post.
struct TipSheet: View {
    let handle: String
    let displayName: String
    let currency: String
    var postId: String? = nil
    var onSent: () -> Void = {}

    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var selectedAmountMinor: Int? = 500
    @State private var customAmount = ""
    @State private var message = ""
    @State private var isBusy = false
    @State private var isSent = false
    @State private var error: String?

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
                TextField("Add a message (optional)", text: $message, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1...3)
                if let error {
                    Text(error).font(.footnote).foregroundStyle(.red)
                }
                Button {
                    Task { await send() }
                } label: {
                    if isBusy {
                        ProgressView().tint(.white)
                    } else {
                        Text(sendLabel)
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(amountMinor == nil || isBusy)
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("monetisation.tip.confirm")
            }
        }
        .padding()
    }

    private var sendLabel: String {
        guard let amount = amountMinor else { return "Send tip" }
        return "Send \(SettingsMoney.format(minor: amount, currency: currency))"
    }

    private func send() async {
        guard let amount = amountMinor, !isBusy else { return }
        guard app.auth.isSignedIn else {
            error = "Sign in to send a tip."
            return
        }
        isBusy = true
        error = nil
        do {
            let checkout = try await service.sendTip(
                handle: handle,
                amountMinor: amount,
                currency: currency,
                message: message.trimmingCharacters(in: .whitespacesAndNewlines),
                postId: postId
            )
            if let url = MonetisationCheckoutFlow.checkoutURL(checkout) {
                openURL(url)
                app.navigation.flash("Complete payment in the browser to finish your tip", symbol: "creditcard")
                dismiss()
            } else {
                isSent = true
                HapticEngine.shared.play(.lightImpact)
                onSent()
            }
        } catch {
            if MonetisationAvailability.isNotLive(error) {
                self.error = "Tips aren't live yet. Try again once creator monetisation is switched on."
            } else {
                self.error = SettingsRemoteError.message(error, fallback: "Couldn't send the tip. Try again.")
            }
        }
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
    @Environment(\.openURL) private var openURL
    @State private var items: [GiftCatalogueItem]?
    @State private var selectedGiftId: String?
    @State private var quantity = 1
    @State private var isBusy = false
    @State private var isSent = false
    @State private var error: String?
    @State private var notLive = false

    private var service: MonetisationService { MonetisationService(client: app.client) }
    private var selectedGift: GiftCatalogueItem? { items?.first { $0.id == selectedGiftId } }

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
                        Button {
                            Task { await send(gift) }
                        } label: {
                            if isBusy {
                                ProgressView().tint(.white)
                            } else {
                                Text("Send \(quantity == 1 ? "gift" : "\(quantity) gifts") · \(SettingsMoney.format(minor: gift.priceMinor * quantity, currency: gift.currency))")
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(isBusy)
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
    }

    private func giftCell(_ gift: GiftCatalogueItem) -> some View {
        Button {
            selectedGiftId = gift.id
            HapticEngine.shared.play(.selection)
        } label: {
            VStack(spacing: 6) {
                Image(systemName: gift.displaySymbol)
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
                .stroke(selectedGiftId == gift.id ? Color.accentColor : Color.primary.opacity(0.15), lineWidth: 1)
        )
        .accessibilityIdentifier("monetisation.gift.\(gift.id)")
    }

    private func load() async {
        do {
            let catalogue = try await service.giftCatalogue()
            items = catalogue
            selectedGiftId = catalogue.first?.id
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
        do {
            let checkout: MonetisationCheckout
            switch target {
            case .post(let postId, _, _):
                checkout = try await service.sendGift(postId: postId, giftId: gift.id, quantity: quantity)
            case .live(let streamId, _, _):
                checkout = try await service.sendLiveGift(streamId: streamId, giftId: gift.id, quantity: quantity)
            }
            if let url = MonetisationCheckoutFlow.checkoutURL(checkout) {
                openURL(url)
                app.navigation.flash("Complete payment in the browser to finish your gift", symbol: "creditcard")
                dismiss()
            } else {
                isSent = true
                HapticEngine.shared.play(.lightImpact)
                onSent()
            }
        } catch {
            if MonetisationAvailability.isNotLive(error) {
                notLive = true
            } else {
                self.error = SettingsRemoteError.message(error, fallback: "Couldn't send the gift. Try again.")
            }
        }
        isBusy = false
    }
}

/// Which monetisation sheet a profile is presenting.
enum ProfileMonetisationSheet: Identifiable, Equatable {
    case subscribe(CreatorMonetisationState)
    case tip(CreatorMonetisationState)

    var id: String {
        switch self {
        case .subscribe: "subscribe"
        case .tip: "tip"
        }
    }
}
