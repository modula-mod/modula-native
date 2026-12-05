import Foundation

// MARK: - Creator monetisation (P2)
//
// Client contract for the P2 server routes (FEATURES.md section 12, P2;
// server migration 142, built in parallel by the server agent). The routes
// did not exist when this client was written, so every call degrades
// honestly: a 404 from the server means "monetisation isn't live yet" and
// the UI hides the Subscribe / Tip / Gift affordances instead of faking
// success. See `MonetisationAvailability.isNotLive`.
//
// Contract assumptions (flagged for Andrei and for the server agent):
//  A1  Amounts are integer minor units (pence/cents) with an ISO currency
//      code. Subscription bands follow the FEATURES section 12 model,
//      $0.99-$99.99 a month; the client validates 99...9999 minor units
//      per tier. The server is the authority on the final price.
//  A2  Stripe is the payment provider (coordinator decision, 23:31),
//      behind a server-side abstraction. The app never touches Stripe
//      directly: a subscribe / tip / gift call either completes on the
//      server or returns a `checkoutUrl`, which the app opens in the
//      in-app browser. No payment keys live in the app.
//  A3  Tips and gifts are money movement, so every send carries an
//      Idempotency-Key: a retry can never double-charge.
//  A4  Premium tiers / membership are flag-gated off in production
//      (`config.premium.enabled`). Creator monetisation is independent of
//      that flag and is gated only by these P2 routes existing.
//  A5  The server enforces eligibility (age, payouts, provider account).
//      The client shows the server's error text, never a local guess.
//  A6  Payouts reuse the existing ledger (`GET /v1/creator/payouts`);
//      the dashboard links there. There is no new withdraw action in
//      the app: payout threshold and schedule are server decisions
//      (open, P2-2 in the audit).

/// A creator's monthly subscription tier.
struct CreatorSubscriptionTier: Decodable, Sendable, Equatable, Identifiable {
    let id: String
    let name: String
    let priceMinor: Int
    let currency: String
    let description: String?
    let perks: [String]
    let subscriberCount: Int?
    let active: Bool?

    var isActive: Bool { active ?? true }
    var formattedPrice: String { SettingsMoney.format(minor: priceMinor, currency: currency) }
}

/// What a viewer can do for one creator, plus the creator's tiers.
/// Returned by `GET /v1/creators/{handle}/monetisation`. One probe drives
/// the Subscribe / Tip / Gift buttons on a profile and on a post.
struct CreatorMonetisationState: Decodable, Sendable, Equatable {
    let subscriptionsEnabled: Bool
    let tipsEnabled: Bool
    let giftsEnabled: Bool
    let currency: String
    let tiers: [CreatorSubscriptionTier]
    let viewerSubscription: ViewerSubscription?

    var activeTiers: [CreatorSubscriptionTier] { tiers.filter(\.isActive) }
}

/// The signed-in viewer's subscription to one creator, when there is one.
struct ViewerSubscription: Decodable, Sendable, Equatable {
    let tierId: String
    let tierName: String
    let priceMinor: Int
    let currency: String
    let renewsAt: String?
    let status: String

    var formattedPrice: String { SettingsMoney.format(minor: priceMinor, currency: currency) }
}

/// One gift from the catalogue (`GET /v1/gifts`).
struct GiftCatalogueItem: Decodable, Sendable, Equatable, Identifiable {
    let id: String
    let name: String
    let priceMinor: Int
    let currency: String
    /// SF Symbol name for the gift artwork. The server sends a symbol such
    /// as "rose" or "gift.fill"; the client falls back to "gift" for any
    /// unknown value rather than showing nothing.
    let symbol: String?
    let description: String?

    var displaySymbol: String {
        guard let symbol, !symbol.isEmpty else { return "gift" }
        return symbol
    }

    var formattedPrice: String { SettingsMoney.format(minor: priceMinor, currency: currency) }
}

struct GiftCatalogueResponse: Decodable, Sendable, Equatable {
    let items: [GiftCatalogueItem]
}

/// What a subscribe / tip / gift call returns. Either the payment
/// completed on the server (`status == "active"` / `"completed"`) or the
/// fan must finish it in the provider checkout (`checkoutUrl` set).
struct MonetisationCheckout: Decodable, Sendable, Equatable {
    let status: String
    let checkoutUrl: String?
    let subscriptionId: String?
    let tipId: String?
    let giftId: String?

    var needsCheckout: Bool {
        status == "checkout_required" && checkoutUrl != nil
    }
}

/// One entry in the creator's earnings activity.
struct MonetisationEvent: Decodable, Sendable, Equatable, Identifiable {
    let id: String
    /// "subscription", "tip", "gift", "payout" or "fee".
    let kind: String
    let amountMinor: Int
    let currency: String
    let description: String
    let occurredAt: String
    let actorHandle: String?

    var formattedAmount: String { SettingsMoney.format(minor: amountMinor, currency: currency) }
}

/// The creator dashboard summary (`GET /v1/creator/monetisation`).
struct MonetisationSummary: Decodable, Sendable, Equatable {
    let currency: String
    let subscriptionEarningsMinor: Int
    let tipEarningsMinor: Int
    let giftEarningsMinor: Int
    let grossMinor: Int
    let netMinor: Int
    let payoutBalanceMinor: Int
    let subscriberCount: Int
    let activeSubscriptionCount: Int
    let recent: [MonetisationEvent]
    let tiers: [CreatorSubscriptionTier]

    var formattedNet: String { SettingsMoney.format(minor: netMinor, currency: currency) }
    var formattedPayoutBalance: String { SettingsMoney.format(minor: payoutBalanceMinor, currency: currency) }
}

/// One subscriber on the creator dashboard (`GET /v1/creator/subscribers`).
struct CreatorSubscriber: Decodable, Sendable, Equatable, Identifiable {
    let id: String
    let handle: String
    let displayName: String
    let avatarUrl: String?
    let tierId: String
    let tierName: String
    let since: String
    let renewsAt: String?
}

struct CreatorSubscribersResponse: Decodable, Sendable, Equatable {
    let items: [CreatorSubscriber]
}

/// One of the signed-in user's own subscriptions (`GET /v1/me/subscriptions`).
struct MySubscription: Decodable, Sendable, Equatable, Identifiable {
    let id: String
    let creatorHandle: String
    let creatorDisplayName: String
    let tierId: String
    let tierName: String
    let priceMinor: Int
    let currency: String
    let renewsAt: String?
    let status: String

    var formattedPrice: String { SettingsMoney.format(minor: priceMinor, currency: currency) }
}

struct MySubscriptionsResponse: Decodable, Sendable, Equatable {
    let subscriptions: [MySubscription]
}

/// Maps a failed monetisation request to what the UI may honestly say.
enum MonetisationAvailability {
    /// True when the server has no such route yet (P2 not deployed). The
    /// UI treats this as "not live yet", not as an error to retry loudly.
    /// A 404 can also mean an unknown handle, but every probe here is for
    /// a handle that already resolved to a real profile or post, so a
    /// route 404 is the plausible reading.
    nonisolated static func isNotLive(_ error: Error) -> Bool {
        if case APIError.rejected(404, _) = error { return true }
        return false
    }
}
