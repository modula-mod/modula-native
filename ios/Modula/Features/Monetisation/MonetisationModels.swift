import Foundation

// MARK: - Creator monetisation (P2)
//
// Client contract for the P2 server routes (server migration 142, PR #367).
// The server is the money authority: amounts are integer minor units, tiers
// are fixed server config, and every payment returns a Stripe clientSecret
// the app confirms with the Stripe SDK (PaymentSheet). The app never touches
// Stripe directly and holds no payment keys of its own. When the P2 routes
// are not live yet the server 404s and the UI hides the Subscribe / Tip /
// Gift affordances instead of faking success. See
// `MonetisationAvailability.isNotLive`.
//
// What the server does NOT provide (so the client does not ask for it):
//  - No per-creator probe: there is no GET /v1/creators/{handle}/monetisation.
//    Tiers are fixed config, identical for every creator, so the fan reads
//    them from GET /v1/creator/monetisation (the signed-in user's status).
//    Whether a creator has monetisation enabled is enforced by the server at
//    action time (CONFLICT "This creator has not enabled monetisation yet").
//  - No tier create / edit / pause routes: tiers are fixed server config.
//  - No earnings breakdown, recent activity or subscriber counts on the
//    status DTO: the dashboard shows balances, tiers and subscribers only;
//    earnings detail lives in the payouts ledger.
//  - No GET /v1/me/subscriptions: the fan's own subscriptions come from
//    GET /v1/creator/subscriptions (fan perspective, with creatorHandle).
//  - No publishable key in the status DTO yet: the Stripe SDK needs one to
//    confirm a payment, so the presenter reads the optional
//    `publishableKey` field when the server sends it and says so plainly
//    while it does not. See `StripePaymentPresenter`.

/// A creator's monthly subscription tier. Fixed server config: the server
/// sends the same tiers for every creator, and there is no create, edit or
/// pause route.
struct CreatorSubscriptionTier: Decodable, Sendable, Equatable, Identifiable {
    let id: String
    let name: String
    let priceMinor: Int
    let currency: String
    let perks: [String]

    var formattedPrice: String { SettingsMoney.format(minor: priceMinor, currency: currency) }
}

/// The signed-in user's creator status (`GET /v1/creator/monetisation`).
/// This is also where the fan reads the fixed tiers: they are identical for
/// every creator.
struct MonetisationStatus: Decodable, Sendable, Equatable {
    let monetisationEnabled: Bool
    let provider: String
    let providerConfigured: Bool
    let payoutsEnabled: Bool
    let payoutsReason: String?
    let creatorEnabled: Bool
    let payoutAccountConnected: Bool
    let currency: String
    let creatorShare: Double
    let tipPlatformFee: Double
    let payoutThresholdMinor: Int
    let tiers: [CreatorSubscriptionTier]
    let balances: [MonetisationBalance]
    /// Stripe publishable key for the SDK, when the server sends one.
    /// Absent until the server exposes it; payments cannot be confirmed
    /// in-app without it.
    let publishableKey: String?

    enum CodingKeys: String, CodingKey {
        case monetisationEnabled, provider, providerConfigured, payoutsEnabled, payoutsReason
        case creatorEnabled, payoutAccountConnected, currency, creatorShare, tipPlatformFee
        case payoutThresholdMinor, tiers, balances, publishableKey
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        monetisationEnabled = try container.decode(Bool.self, forKey: .monetisationEnabled)
        provider = try container.decode(String.self, forKey: .provider)
        providerConfigured = try container.decode(Bool.self, forKey: .providerConfigured)
        payoutsEnabled = try container.decode(Bool.self, forKey: .payoutsEnabled)
        payoutsReason = try container.decodeIfPresent(String.self, forKey: .payoutsReason)
        creatorEnabled = try container.decode(Bool.self, forKey: .creatorEnabled)
        payoutAccountConnected = try container.decode(Bool.self, forKey: .payoutAccountConnected)
        currency = try container.decode(String.self, forKey: .currency)
        creatorShare = try container.decode(Double.self, forKey: .creatorShare)
        tipPlatformFee = try container.decode(Double.self, forKey: .tipPlatformFee)
        payoutThresholdMinor = try container.decode(Int.self, forKey: .payoutThresholdMinor)
        tiers = try container.decode([CreatorSubscriptionTier].self, forKey: .tiers)
        balances = try container.decode([MonetisationBalance].self, forKey: .balances)
        publishableKey = try container.decodeIfPresent(String.self, forKey: .publishableKey)
    }
}

/// One ledger balance on the creator status (the withdrawable balance).
struct MonetisationBalance: Decodable, Sendable, Equatable {
    let currency: String
    let amountMinor: Int

    var formattedAmount: String { SettingsMoney.format(minor: amountMinor, currency: currency) }
}

/// What enabling creator monetisation returns
/// (`POST /v1/creator/monetisation/enable`).
struct CreatorEnablement: Decodable, Sendable, Equatable {
    let enabled: Bool
    let payoutAccountConnected: Bool
}

/// One subscription, as the server returns it
/// (`GET /v1/creator/subscriptions` from the fan side, and
/// `GET /v1/creator/subscribers` from the creator side). The fan side
/// carries `creatorHandle`; the creator side carries `fanHandle`.
struct CreatorSubscription: Decodable, Sendable, Equatable, Identifiable {
    let subscriptionId: String
    let fanAccountId: String
    let creatorAccountId: String
    let tierId: String
    let status: String
    let provider: String
    let providerReference: String?
    let currentPeriodStart: String?
    let currentPeriodEnd: String?
    let cancelAtPeriodEnd: Bool
    let createdAt: String
    let updatedAt: String
    let creatorHandle: String?
    let fanHandle: String?

    var id: String { subscriptionId }

    /// Live statuses, matching the server's LIVE_SUBSCRIPTION_STATUSES.
    var isLive: Bool {
        status == "pending_payment" || status == "active" || status == "cancelling" || status == "past_due"
    }

    var renewsDate: Date? {
        guard let currentPeriodEnd else { return nil }
        return SettingsISODate.parse(currentPeriodEnd)
    }
}

struct CreatorSubscriptionsResponse: Decodable, Sendable, Equatable {
    let items: [CreatorSubscription]
}

/// One tip, as the server returns it.
struct Tip: Decodable, Sendable, Equatable {
    let tipId: String
    let creatorAccountId: String
    let senderAccountId: String
    let amountMinor: Int
    let currency: String
    let message: String?
    let status: String
    let provider: String
    let providerReference: String?
    let createdAt: String
    let updatedAt: String
}

/// One sent gift, as the server returns it.
struct SentGift: Decodable, Sendable, Equatable {
    let giftId: String
    let creatorAccountId: String
    let senderAccountId: String
    let catalogueGiftId: String
    let targetKind: String
    let targetId: String
    let quantity: Int
    let amountMinor: Int
    let currency: String
    let status: String
    let provider: String
    let providerReference: String?
    let createdAt: String
    let updatedAt: String
}

/// What a subscribe call returns: the subscription plus the Stripe
/// clientSecret for the first invoice's payment (null when no payment is
/// needed). The app confirms a non-null clientSecret with the Stripe SDK.
struct SubscriptionPayment: Decodable, Sendable, Equatable {
    let subscription: CreatorSubscription
    let clientSecret: String?
    let provider: String

    var needsConfirmation: Bool { clientSecret != nil }
}

/// What a tip call returns, same shape as a subscribe.
struct TipPayment: Decodable, Sendable, Equatable {
    let tip: Tip
    let clientSecret: String?
    let provider: String

    var needsConfirmation: Bool { clientSecret != nil }
}

/// What a gift call returns, same shape as a subscribe.
struct GiftPayment: Decodable, Sendable, Equatable {
    let gift: SentGift
    let clientSecret: String?
    let provider: String

    var needsConfirmation: Bool { clientSecret != nil }
}

/// One gift from the catalogue (`GET /v1/gifts`). The server sends no
/// artwork symbol and no description: the cell renders a fixed gift symbol.
struct GiftCatalogueItem: Decodable, Sendable, Equatable, Identifiable {
    let giftId: String
    let code: String
    let name: String
    let priceMinor: Int
    let currency: String

    var id: String { giftId }

    var formattedPrice: String { SettingsMoney.format(minor: priceMinor, currency: currency) }
}

struct GiftCatalogueResponse: Decodable, Sendable, Equatable {
    let currency: String
    let gifts: [GiftCatalogueItem]
}

/// Tip amount rules, mirroring the server's single-payment bounds. The
/// server stays the authority; this only fails fast with a clear message.
enum MonetisationTipRules {
    /// Server minimum single payment, in minor units.
    static let minimumMinor = 50

    static func isValidAmount(_ minor: Int) -> Bool { minor >= minimumMinor }
}

/// Maps a failed monetisation request to what the UI may honestly say.
enum MonetisationAvailability {
    /// True when the server has no such route yet (P2 not deployed). The
    /// UI treats this as "not live yet", not as an error to retry loudly.
    /// A 404 can also mean an unknown handle, but every call here is for a
    /// route or a handle that already resolved, so a route 404 is the
    /// plausible reading.
    nonisolated static func isNotLive(_ error: Error) -> Bool {
        if case APIError.rejected(404, _) = error { return true }
        return false
    }
}
