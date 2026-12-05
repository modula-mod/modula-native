import Foundation

// MARK: - Creator monetisation service (P2)
//
// Thin client over the P2 contract in MonetisationModels.swift. Every
// money-moving call (subscribe / tip / gift) sends an Idempotency-Key so a
// retry can never double-charge. Checkout is server-driven: when the server
// answers with a `checkoutUrl`, the caller opens it in the in-app browser
// (see `MonetisationCheckoutFlow`) and the server confirms the payment.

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

    // MARK: Fan-facing reads (viewer-aware; work signed out too)

    /// One probe driving the Subscribe / Tip / Gift buttons for a creator.
    func creatorState(handle: String) async throws -> CreatorMonetisationState {
        let value = try await client.json("GET", path: "/v1/creators/\(Self.escaped(handle))/monetisation")
        return try GreenfieldValueDecoder.decode(CreatorMonetisationState.self, from: value)
    }

    /// The gift catalogue, cheapest first as the server returns it.
    func giftCatalogue() async throws -> [GiftCatalogueItem] {
        let value = try await client.json("GET", path: "/v1/gifts")
        let response = try GreenfieldValueDecoder.decode(GiftCatalogueResponse.self, from: value)
        return response.items
    }

    // MARK: Fan actions (money moves; idempotency-keyed)

    /// Subscribe to a creator tier. Returns a checkout when the provider
    /// needs the fan to complete payment in the browser.
    func subscribe(handle: String, tierId: String) async throws -> MonetisationCheckout {
        try await decoded(
            MonetisationCheckout.self,
            method: "POST",
            path: "/v1/creators/\(Self.escaped(handle))/subscriptions",
            body: .object(["tierId": .string(tierId)]),
            idempotencyKey: UUID().uuidString
        )
    }

    /// Cancel the viewer's subscription to a creator.
    func cancelSubscription(handle: String) async throws {
        _ = try await client.authenticatedJSON("DELETE", path: "/v1/creators/\(Self.escaped(handle))/subscriptions")
    }

    /// The signed-in user's own active subscriptions.
    func mySubscriptions() async throws -> [MySubscription] {
        let response = try await decoded(MySubscriptionsResponse.self, method: "GET", path: "/v1/me/subscriptions")
        return response.subscriptions
    }

    /// One-time tip to a creator. `postId` is set when the tip is sent
    /// from a post, so the creator sees what prompted it.
    func sendTip(
        handle: String,
        amountMinor: Int,
        currency: String,
        message: String?,
        postId: String?
    ) async throws -> MonetisationCheckout {
        var fields: [String: JSONValue] = [
            "amountMinor": .number(Double(amountMinor)),
            "currency": .string(currency),
        ]
        if let message, !message.isEmpty { fields["message"] = .string(message) }
        if let postId { fields["postId"] = .string(postId) }
        return try await decoded(
            MonetisationCheckout.self,
            method: "POST",
            path: "/v1/creators/\(Self.escaped(handle))/tips",
            body: .object(fields),
            idempotencyKey: UUID().uuidString
        )
    }

    /// Send a catalogue gift on a post.
    func sendGift(postId: String, giftId: String, quantity: Int) async throws -> MonetisationCheckout {
        try await decoded(
            MonetisationCheckout.self,
            method: "POST",
            path: "/v1/posts/\(Self.escaped(postId))/gifts",
            body: .object([
                "giftId": .string(giftId),
                "quantity": .number(Double(max(1, quantity))),
            ]),
            idempotencyKey: UUID().uuidString
        )
    }

    /// Send a catalogue gift on a live stream. Entry point for the P1 live
    /// viewer: the live room calls this, the preview in LiveViews does not
    /// (it runs on labelled local preview data, never real money).
    func sendLiveGift(streamId: String, giftId: String, quantity: Int) async throws -> MonetisationCheckout {
        try await decoded(
            MonetisationCheckout.self,
            method: "POST",
            path: "/v1/live/streams/\(Self.escaped(streamId))/gifts",
            body: .object([
                "giftId": .string(giftId),
                "quantity": .number(Double(max(1, quantity))),
            ]),
            idempotencyKey: UUID().uuidString
        )
    }

    // MARK: Creator-facing reads

    /// Earnings, subscribers and recent activity for the dashboard.
    func dashboard() async throws -> MonetisationSummary {
        try await decoded(MonetisationSummary.self, method: "GET", path: "/v1/creator/monetisation")
    }

    /// People subscribed to the signed-in creator.
    func subscribers() async throws -> [CreatorSubscriber] {
        let response = try await decoded(CreatorSubscribersResponse.self, method: "GET", path: "/v1/creator/subscribers")
        return response.items
    }

    // MARK: Tier management

    /// Create a monthly subscription tier. Price bands are $0.99-$99.99
    /// (FEATURES section 12); the client validates the same range.
    func createTier(
        name: String,
        priceMinor: Int,
        currency: String,
        description: String?,
        perks: [String]
    ) async throws -> CreatorSubscriptionTier {
        var fields: [String: JSONValue] = [
            "name": .string(name),
            "priceMinor": .number(Double(priceMinor)),
            "currency": .string(currency),
            "perks": .array(perks.map(JSONValue.string)),
        ]
        if let description, !description.isEmpty { fields["description"] = .string(description) }
        return try await decoded(
            CreatorSubscriptionTier.self,
            method: "POST",
            path: "/v1/creator/subscription-tiers",
            body: .object(fields)
        )
    }

    /// Update a tier (name, price, description, perks) or deactivate it.
    func updateTier(
        tierId: String,
        name: String,
        priceMinor: Int,
        description: String?,
        perks: [String],
        active: Bool
    ) async throws -> CreatorSubscriptionTier {
        var fields: [String: JSONValue] = [
            "name": .string(name),
            "priceMinor": .number(Double(priceMinor)),
            "perks": .array(perks.map(JSONValue.string)),
            "active": .bool(active),
        ]
        if let description, !description.isEmpty { fields["description"] = .string(description) }
        return try await decoded(
            CreatorSubscriptionTier.self,
            method: "PATCH",
            path: "/v1/creator/subscription-tiers/\(Self.escaped(tierId))",
            body: .object(fields)
        )
    }
}

/// Shared checkout handling: when the server answers with a checkout URL,
/// the fan finishes payment in the in-app browser. Returns the URL when a
/// browser should be opened (the caller opens it through the app-wide
/// openURL action, which routes to the in-app browser, and then treats
/// the send as "in progress", not complete). Returns nil when no
/// checkout is needed.
enum MonetisationCheckoutFlow {
    nonisolated static func checkoutURL(_ checkout: MonetisationCheckout) -> URL? {
        guard checkout.needsCheckout, let raw = checkout.checkoutUrl, let url = URL(string: raw) else {
            return nil
        }
        return url
    }
}
