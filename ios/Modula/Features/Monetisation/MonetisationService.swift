import Foundation

// MARK: - Creator monetisation service (P2)
//
// Thin client over the P2 contract in MonetisationModels.swift. Every
// money-moving call (subscribe / tip / gift) sends an Idempotency-Key so a
// retry can never double-charge. The caller holds a stable key per logical
// action (the sheets keep one in @State and rotate it whenever the action
// changes); the service generates a fresh key only when the caller does
// not supply one. Payment completion is server-driven: the server answers
// with a Stripe `clientSecret`, which the app confirms with the Stripe SDK
// (see `StripePaymentPresenter`); there is no checkout URL and no browser
// step. A null clientSecret is not success: the row starts
// pending_payment, so the caller refetches it (the confirmation calls
// below) and shows success only on an explicitly settled server status.

struct MonetisationService {
    let client: GreenfieldClient

    init(client: GreenfieldClient) {
        self.client = client
    }

    private static func escaped(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? value
    }

    private func decoded<T: Decodable>(
        _ type: T.Type,
        method: String,
        path: String,
        body: JSONValue? = nil,
        idempotencyKey: String? = nil
    ) async throws -> T {
        let value: JSONValue
        if let idempotencyKey {
            value = try await client.authenticatedJSON(method, path: path, body: body, idempotencyKey: idempotencyKey)
        } else {
            value = try await client.authenticatedJSON(method, path: path, body: body)
        }
        return try GreenfieldValueDecoder.decode(T.self, from: value)
    }

    // MARK: Creator status + catalogue (signed-in reads)

    /// The signed-in user's creator status, including the fixed
    /// subscription tiers (identical for every creator) and the ledger
    /// balances. A 404 means the P2 routes are not live yet.
    func status() async throws -> MonetisationStatus {
        try await decoded(MonetisationStatus.self, method: "GET", path: "/v1/creator/monetisation")
    }

    /// Enable creator monetisation for the signed-in user.
    func enableCreator() async throws -> CreatorEnablement {
        try await decoded(CreatorEnablement.self, method: "POST", path: "/v1/creator/monetisation/enable")
    }

    /// The gift catalogue, cheapest first as the server returns it.
    func giftCatalogue() async throws -> [GiftCatalogueItem] {
        let response = try await decoded(GiftCatalogueResponse.self, method: "GET", path: "/v1/gifts")
        return response.gifts
    }

    // MARK: Fan actions (money moves; idempotency-keyed)

    /// Subscribe to a creator tier. Returns the subscription plus a
    /// clientSecret when the first invoice needs the fan to complete
    /// payment with the Stripe SDK. Pass a stable `idempotencyKey` per
    /// logical subscribe action so a tap-again retry after a lost
    /// response reuses the key instead of charging twice; nil generates
    /// a fresh key for this one call.
    func subscribe(creatorHandle: String, tierId: String, idempotencyKey: String? = nil) async throws -> SubscriptionPayment {
        try await decoded(
            SubscriptionPayment.self,
            method: "POST",
            path: "/v1/creator/subscriptions",
            body: .object(["creatorHandle": .string(creatorHandle), "tierId": .string(tierId)]),
            idempotencyKey: idempotencyKey ?? UUID().uuidString
        )
    }

    /// Cancel one of the viewer's own subscriptions, by subscription id.
    /// Access runs to the end of the paid month (the server defaults to
    /// cancelling at period end).
    func cancelSubscription(subscriptionId: String) async throws -> CreatorSubscription {
        try await decoded(
            CreatorSubscription.self,
            method: "DELETE",
            path: "/v1/creator/subscriptions/\(Self.escaped(subscriptionId))"
        )
    }

    /// The signed-in user's own subscriptions, as a fan, newest first.
    /// Each row carries the creator's handle, so the caller can find the
    /// viewer's subscription to one creator.
    func mySubscriptions() async throws -> [CreatorSubscription] {
        let response = try await decoded(CreatorSubscriptionsResponse.self, method: "GET", path: "/v1/creator/subscriptions")
        return response.items
    }

    /// One-time tip to a creator. The server takes no post link: a tip
    /// from a post is still just a tip to that post's author. Pass a
    /// stable `idempotencyKey` per logical tip action; nil generates a
    /// fresh key for this one call.
    func sendTip(
        creatorHandle: String,
        amountMinor: Int,
        currency: String,
        message: String?,
        idempotencyKey: String? = nil
    ) async throws -> TipPayment {
        var fields: [String: JSONValue] = [
            "creatorHandle": .string(creatorHandle),
            "amountMinor": .number(Double(amountMinor)),
            "currency": .string(currency),
        ]
        if let message, !message.isEmpty { fields["message"] = .string(message) }
        return try await decoded(
            TipPayment.self,
            method: "POST",
            path: "/v1/creator/tips",
            body: .object(fields),
            idempotencyKey: idempotencyKey ?? UUID().uuidString
        )
    }

    /// Send a catalogue gift on a post. Pass a stable `idempotencyKey`
    /// per logical gift action; nil generates a fresh key for this one
    /// call.
    func sendGift(postId: String, giftId: String, quantity: Int, idempotencyKey: String? = nil) async throws -> GiftPayment {
        try await decoded(
            GiftPayment.self,
            method: "POST",
            path: "/v1/posts/\(Self.escaped(postId))/gifts",
            body: .object([
                "giftId": .string(giftId),
                "quantity": .number(Double(max(1, quantity))),
            ]),
            idempotencyKey: idempotencyKey ?? UUID().uuidString
        )
    }

    /// Send a catalogue gift on a live stream. Entry point for the P1 live
    /// viewer: the live room calls this, the preview in LiveViews does not
    /// (it runs on labelled local preview data, never real money). Pass a
    /// stable `idempotencyKey` per logical gift action; nil generates a
    /// fresh key for this one call.
    func sendLiveGift(streamId: String, giftId: String, quantity: Int, idempotencyKey: String? = nil) async throws -> GiftPayment {
        try await decoded(
            GiftPayment.self,
            method: "POST",
            path: "/v1/live/streams/\(Self.escaped(streamId))/gifts",
            body: .object([
                "giftId": .string(giftId),
                "quantity": .number(Double(max(1, quantity))),
            ]),
            idempotencyKey: idempotencyKey ?? UUID().uuidString
        )
    }

    // MARK: Settlement refetches (audit 17)
    //
    // The create calls and Stripe's PaymentSheet never prove the server
    // settled anything; its webhook does. These refetch the created row
    // by id. There is no live-stream gift list route, so a live gift can
    // never be confirmed in-app today and the sheet says so instead of
    // claiming it was sent.

    func subscriptionConfirmation(subscriptionId: String) async throws -> MonetisationPaymentConfirmation {
        let row = try await mySubscriptions().first { $0.subscriptionId == subscriptionId }
        return .subscription(status: row?.status)
    }

    func tipConfirmation(tipId: String) async throws -> MonetisationPaymentConfirmation {
        let response = try await decoded(TipsResponse.self, method: "GET", path: "/v1/creator/tips?role=sent")
        return .singlePayment(status: response.items.first { $0.tipId == tipId }?.status)
    }

    func postGiftConfirmation(postId: String, giftId: String) async throws -> MonetisationPaymentConfirmation {
        let response = try await decoded(
            PostGiftsResponse.self,
            method: "GET",
            path: "/v1/posts/\(Self.escaped(postId))/gifts"
        )
        return .postGift(isListedAsSettled: response.items.contains { $0.giftId == giftId })
    }

    /// Your own tip rows, one direction (`GET /v1/creator/tips`). The
    /// Money panel reads this only when a fresh status says tips are
    /// live; a developer preview presents no ledger at all.
    func tips(role: String) async throws -> [Tip] {
        let response = try await decoded(
            TipsResponse.self, method: "GET",
            path: "/v1/creator/tips?role=\(role == "sent" ? "sent" : "received")")
        return response.items
    }

    // MARK: Creator-facing reads

    /// People subscribed to the signed-in creator, newest first. Each row
    /// carries the fan's handle and the tier id.
    func subscribers() async throws -> [CreatorSubscription] {
        let response = try await decoded(CreatorSubscriptionsResponse.self, method: "GET", path: "/v1/creator/subscribers")
        return response.items
    }
}
