import Foundation

// MARK: - modula Money v1 capability (tips only)
//
// Andrei, 2026-12-17: "Build the Money UI native, invisible until
// payments are real" and "But for developers is visible, just not
// working".
//
// What the server actually sends today (verified 2026-12-17 against
// modula-latest main and the open fail-closed tips PR #613):
// `GET /v1/creator/monetisation` returns monetisationEnabled, provider,
// providerConfigured, payoutsEnabled, payoutsReason, creatorEnabled,
// payoutAccountConnected, currency, creatorShare, tipPlatformFee,
// payoutThresholdMinor, tiers and balances. It sends no publishable key,
// no per-feature money capability, no viewer age/eligibility, no country
// support, no onboarding/KYC state, no tip presets or limits, no quote,
// and there is no per-creator eligibility probe. Every field below is
// therefore decoded-optional and missing, malformed, stale or errored
// data fails closed: a normal user sees no Money surface at all.
//
// The exact contract that turns Money on for a normal user, all of it
// server-sent on that same status response, fresh (see
// `MoneyGate.freshInterval`):
//
//   monetisationEnabled == true
//   providerConfigured == true
//   publishableKey present and non-blank
//   tipPlatformFee == 0
//   money.tipsEnabled == true
//   money.quoteEnabled == true
//   money.viewerEligibility == "eligible_adult"   (18+, assured server-side)
//   money.countrySupported == true
//
// Tipping another person additionally needs a real per-creator
// eligibility answer (`.eligible` below). No such probe exists yet, so
// every post, comment and identity entry passes `.unknown` today and a
// normal user cannot see one even if the flags above flip first. The
// viewer's own status is never used to claim a creator can receive tips.
//
// Subscriptions, gifts and tiers are not v1. They stay invisible even if
// tips switch on and even if a future server sends
// money.subscriptionsEnabled / money.giftsEnabled; those fields decode
// only so the contract is explicit, and nothing reads them as permission.
//
// Developer signal: #912 shipped DEBUG only, because the app had no
// server-driven developer signal. The status response now gains an
// optional boolean `viewerIsDeveloper` (server slice in parallel,
// 2026-12-17). Only an explicit true on this same fresh (<=300s),
// successful, non-minor read lets a Release build look at exactly the
// marked not-working preview a DEBUG build sees. Absent (current
// production), null, malformed, false, stale, failed, nil or minor is
// not a developer. DEBUG behaviour is preserved. There is no client
// toggle, the signal is never persisted or cached beyond the existing
// freshness window of the status that carried it, every surface clears
// its status on an account or identity switch, and a read that lands
// after a switch is dropped (see loadMoneyStatus). It grants the
// preview only: never live, never an amount, never a payment action.
// Static surfaces with no fresh read -- Settings search, commands and
// recents -- stay closed in Release rather than caching this signal.

/// The optional `money` object on `GET /v1/creator/monetisation`.
/// Absent today. Each field decodes independently: one malformed field
/// becomes nil (and so fails its gate) instead of failing the whole
/// status read the Creator Dashboard also depends on.
struct MoneyServerCapability: Decodable, Sendable, Equatable {
    let tipsEnabled: Bool?
    /// Decoded for an explicit contract only; never permission in v1.
    let subscriptionsEnabled: Bool?
    /// Decoded for an explicit contract only; never permission in v1.
    let giftsEnabled: Bool?
    let quoteEnabled: Bool?
    /// "eligible_adult", "minor", or anything else, which is unknown.
    let viewerEligibility: String?
    let countrySupported: Bool?
    /// "not_started", "needs_information", "in_review", "ready" or
    /// "restricted", from the payments provider via the server.
    let onboardingState: String?
    let tipCurrency: String?
    let tipPresetsMinor: [Int]?
    let tipMinimumMinor: Int?
    let tipMaximumMinor: Int?
    /// Provider-ledger figures, only ever shown when the server sends
    /// them. The internal ledger `balances` are never presented here.
    let pendingPayoutMinor: Int?
    let paidOutMinor: Int?

    enum CodingKeys: String, CodingKey {
        case tipsEnabled, subscriptionsEnabled, giftsEnabled, quoteEnabled
        case viewerEligibility, countrySupported, onboardingState
        case tipCurrency, tipPresetsMinor, tipMinimumMinor, tipMaximumMinor
        case pendingPayoutMinor, paidOutMinor
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func field<T: Decodable>(_ type: T.Type, _ key: CodingKeys) -> T? {
            (try? container.decodeIfPresent(type, forKey: key)) ?? nil
        }
        tipsEnabled = field(Bool.self, .tipsEnabled)
        subscriptionsEnabled = field(Bool.self, .subscriptionsEnabled)
        giftsEnabled = field(Bool.self, .giftsEnabled)
        quoteEnabled = field(Bool.self, .quoteEnabled)
        viewerEligibility = field(String.self, .viewerEligibility)
        countrySupported = field(Bool.self, .countrySupported)
        onboardingState = field(String.self, .onboardingState)
        tipCurrency = field(String.self, .tipCurrency)
        tipPresetsMinor = field([Int].self, .tipPresetsMinor)
        tipMinimumMinor = field(Int.self, .tipMinimumMinor)
        tipMaximumMinor = field(Int.self, .tipMaximumMinor)
        pendingPayoutMinor = field(Int.self, .pendingPayoutMinor)
        paidOutMinor = field(Int.self, .paidOutMinor)
    }

    var viewer: MoneyViewerEligibility {
        MoneyViewerEligibility(serverValue: viewerEligibility)
    }

    var onboarding: MoneyOnboardingState {
        MoneyOnboardingState(serverValue: onboardingState)
    }

    /// Presets the sheet may offer: server-sent, positive, inside any
    /// server-sent limits, de-duplicated and in server order. The client
    /// invents no amount, so an absent list stays empty.
    var usablePresetsMinor: [Int] {
        var seen = Set<Int>()
        return (tipPresetsMinor ?? []).filter { amount in
            guard amount > 0, seen.insert(amount).inserted else { return false }
            if let tipMinimumMinor, amount < tipMinimumMinor { return false }
            if let tipMaximumMinor, amount > tipMaximumMinor { return false }
            return true
        }
    }
}

/// What the server has positively told us about the viewer's age.
/// Self-declared local data is never consulted here.
enum MoneyViewerEligibility: Equatable, Sendable {
    case eligibleAdult
    case minor
    case unknown

    init(serverValue: String?) {
        switch serverValue {
        case "eligible_adult": self = .eligibleAdult
        case "minor": self = .minor
        default: self = .unknown
        }
    }
}

/// Whether one named creator may receive a tip, from a per-creator
/// probe. That probe does not exist yet, so call sites pass `.unknown`;
/// the case exists so wiring the probe later is a data change, not a
/// redesign, and so the gate can be tested whole today.
enum MoneyRecipientEligibility: Equatable, Sendable {
    case eligible
    case ineligible
    case unknown
}

/// Creator payout onboarding, provider-owned. modula draws no KYC form;
/// it only names the state the server sent.
enum MoneyOnboardingState: Equatable, Sendable {
    case notStarted
    case needsInformation
    case inReview
    case ready
    case restricted
    case unknown

    init(serverValue: String?) {
        switch serverValue {
        case "not_started": self = .notStarted
        case "needs_information": self = .needsInformation
        case "in_review": self = .inReview
        case "ready": self = .ready
        case "restricted": self = .restricted
        default: self = .unknown
        }
    }

    var title: String {
        switch self {
        case .notStarted: "Not started"
        case .needsInformation: "Needs information"
        case .inReview: "In review"
        case .ready: "Ready to receive tips"
        case .restricted: "Restricted"
        case .unknown: "Not connected"
        }
    }

    var detail: String {
        switch self {
        case .notStarted:
            "Receiving tips needs identity and payout checks by the payments provider. That has not started."
        case .needsInformation:
            "The payments provider needs more information. Those questions are asked by the provider, never in modula."
        case .inReview:
            "The payments provider is reviewing your details. Tips stay off until it says you are ready."
        case .ready:
            "The payments provider has finished its checks."
        case .restricted:
            "The payments provider has restricted payouts. modula cannot override that."
        case .unknown:
            "Payments aren't connected yet, so there is no payout setup to show."
        }
    }
}

/// The only three things a Money surface can be.
enum MoneyVisibility: Equatable, Sendable {
    /// Absent. No button, row, hint, teaser or empty state.
    case hidden
    /// A DEBUG build, or a viewer the fresh server status explicitly
    /// calls a developer, looking at the real UI: clearly marked not
    /// working, every payment action disabled, no amount real.
    case developerPreview
    /// Positively told by a fresh server status that payments are real.
    case live

    var isVisible: Bool { self != .hidden }
}

/// A server quote for one tip. No quote endpoint exists today and this
/// build fetches none, so no production path holds one; the type exists
/// so the confirm rule -- figures only from a quote, never computed on
/// the client -- is modelled and tested rather than promised.
struct MoneyTipQuote: Equatable, Sendable {
    let currency: String
    let tipMinor: Int
    let providerFeeMinor: Int
    let modulaFeeMinor: Int
    let totalPaidMinor: Int
    let amountReceivedMinor: Int
    let expiresAt: Date

    /// Usable only whole: a positive tip, no negative fee, modula taking
    /// exactly nothing, both totals present, and not expired.
    func isUsable(now: Date = Date()) -> Bool {
        !currency.isEmpty && tipMinor > 0 && providerFeeMinor >= 0
            && modulaFeeMinor == 0 && totalPaidMinor > 0
            && amountReceivedMinor > 0 && expiresAt > now
    }
}

/// What MonetisationSettingsHost may draw for one typed settings route.
/// Routing itself grants nothing: a deep link, a posted modula link, a
/// DEBUG previews row, search and commands all land in that one host,
/// and this decision is the only door. Dashboard insights and commerce
/// invoices are named exceptions, never Money permission.
enum MoneySettingsRouteDecision: Equatable, Sendable {
    /// No money page at all: a generic unavailable page, no money copy,
    /// no amounts, and the payouts ledger is never fetched.
    case hidden
    /// Developer preview only (DEBUG, or fresh viewerIsDeveloper true),
    /// after a successful fresh non-minor read: the marked not-working
    /// banner and nothing else. No amounts, no payouts fetch.
    case developerPreview
    /// The whole fresh tips contract. Only this decision, on the payouts
    /// route, may instantiate the ledger view that fetches payouts.
    case live
    /// Creator insights, which gate their own money sections.
    case dashboardInsights
    /// Premium / commerce billing history (/v1/commerce/invoices), not
    /// creator Money. Gating it on tips would break commerce billing.
    case commerceInvoices
}

enum MoneyGate {
    /// A status older than this decides nothing. Money surfaces refetch
    /// when they appear; a cached copy from earlier in the session can
    /// never keep a surface alive after a kill switch.
    static let freshInterval: TimeInterval = 300

    /// V1 is tips only, whatever any server flag says.
    static let subscriptionsVisibleInV1 = false
    static let giftsVisibleInV1 = false
    /// The pre-Money subscribe / tip / gift sheets have client-invented
    /// amounts and no server quote. Their sends refuse outright, so the
    /// Stripe presenter behind them is unreachable in this build.
    static let legacyPaymentSheetsMayPay = false

    static func isFresh(fetchedAt: Date?, now: Date = Date()) -> Bool {
        guard let fetchedAt else { return false }
        let age = now.timeIntervalSince(fetchedAt)
        // A little clock skew is fine; a status from the future is not.
        return age >= -60 && age <= freshInterval
    }

    /// The whole normal-user contract in the file header, and nothing
    /// less. `canAcceptPayments` already requires the server switch, a
    /// configured provider and a non-blank publishable key.
    static func tipsLive(
        status: MonetisationStatus?, fetchedAt: Date?, now: Date = Date()
    ) -> Bool {
        guard isFresh(fetchedAt: fetchedAt, now: now), let status,
              status.canAcceptPayments, status.tipPlatformFee == 0,
              let money = status.money else { return false }
        return money.tipsEnabled == true
            && money.quoteEnabled == true
            && money.viewer == .eligibleAdult
            && money.countrySupported == true
    }

    /// Who may look at the not-working preview, given a status that has
    /// already passed the fresh, successful, non-minor guards at the
    /// call site: a DEBUG build (developerMode, #912 behaviour) or an
    /// explicit server true. Absent, false or malformed (nil) is not a
    /// developer. This is the only place the server signal is read, so
    /// no surface can honour it without those guards.
    static func mayPreview(status: MonetisationStatus, developerMode: Bool) -> Bool {
        developerMode || status.viewerIsDeveloper == true
    }

    /// Your own Money panel and its doors, and every dashboard or studio
    /// money section. An explicit minor answer hides Money in every
    /// build; unknown age after a successful read hides it from normal
    /// users and is exactly the not-working preview a developer may
    /// look at (DEBUG, or fresh viewerIsDeveloper true; the server
    /// sends no age assurance today, so requiring eligible_adult here
    /// would make the developer signal pointless, while an explicit
    /// minor still hides everything). No successful read, no surface.
    static func ownPanel(
        status: MonetisationStatus?, fetchedAt: Date?,
        developerMode: Bool, now: Date = Date()
    ) -> MoneyVisibility {
        // No preview before a status read has completed successfully:
        // nil is "not read yet" or "the read failed", and either could
        // be an account the server would call a minor.
        guard let status, isFresh(fetchedAt: fetchedAt, now: now) else { return .hidden }
        if status.money?.viewer == .minor { return .hidden }
        if tipsLive(status: status, fetchedAt: fetchedAt, now: now) { return .live }
        return mayPreview(status: status, developerMode: developerMode) ? .developerPreview : .hidden
    }

    /// The settings routes that are Money itself. Dashboard (insights,
    /// own money sections gated) and invoices (commerce billing) are
    /// deliberately not in this set.
    static func isGatedSettingsRoute(_ route: SettingsRoute) -> Bool {
        switch route {
        case .monetisation(.root), .monetisation(.plans), .monetisation(.payouts):
            true
        default:
            false
        }
    }

    /// The host decision for a monetisation settings route, from a fresh
    /// status read the host makes on open. Root, plans and payouts follow
    /// ownPanel exactly, so loading, a failed read, stale data, a minor
    /// and a normal user today are all hidden, and a developer (DEBUG
    /// or fresh viewerIsDeveloper true) gets only the marked preview.
    /// Plans has no live page in v1: it was a designed
    /// subscription teaser, and tips switching on must not drag
    /// subscriptions or a fake plan page in with it.
    static func settingsRoute(
        _ route: MonetisationSettingsRoute,
        status: MonetisationStatus?, fetchedAt: Date?,
        developerMode: Bool, now: Date = Date()
    ) -> MoneySettingsRouteDecision {
        switch route {
        case .dashboard:
            return .dashboardInsights
        case .invoices:
            // Explicit exception: commerce / Premium billing, also the
            // Premium billing-and-invoices door. Not creator Money.
            return .commerceInvoices
        case .root, .plans, .payouts:
            switch ownPanel(status: status, fetchedAt: fetchedAt,
                            developerMode: developerMode, now: now) {
            case .hidden: return .hidden
            case .developerPreview: return .developerPreview
            case .live: return route == .plans ? .hidden : .live
            }
        }
    }

    /// A Tip entry for another person. Live needs the whole tips contract
    /// and a positive per-creator answer; `.unknown` -- today's only
    /// honest value -- is absent for a normal user.
    static func tipEntry(
        status: MonetisationStatus?, fetchedAt: Date?,
        recipient: MoneyRecipientEligibility,
        developerMode: Bool, now: Date = Date()
    ) -> MoneyVisibility {
        guard let status, isFresh(fetchedAt: fetchedAt, now: now) else { return .hidden }
        if status.money?.viewer == .minor { return .hidden }
        if recipient == .eligible,
           tipsLive(status: status, fetchedAt: fetchedAt, now: now) {
            return .live
        }
        return mayPreview(status: status, developerMode: developerMode) ? .developerPreview : .hidden
    }

    /// Per-feature, so tips switching on can never drag the rest in.
    static func subscriptions(
        status: MonetisationStatus?, fetchedAt: Date?,
        developerMode: Bool, now: Date = Date()
    ) -> MoneyVisibility {
        subscriptionsVisibleInV1
            ? ownPanel(status: status, fetchedAt: fetchedAt,
                       developerMode: developerMode, now: now)
            : .hidden
    }

    static func gifts(
        status: MonetisationStatus?, fetchedAt: Date?,
        developerMode: Bool, now: Date = Date()
    ) -> MoneyVisibility {
        giftsVisibleInV1
            ? ownPanel(status: status, fetchedAt: fetchedAt,
                       developerMode: developerMode, now: now)
            : .hidden
    }

    /// Confirm exists only against a live, unexpired server quote. This
    /// build holds no quote, so confirm is disabled with its reason
    /// visible rather than computing a fee on the client.
    static func canConfirm(
        visibility: MoneyVisibility, quote: MoneyTipQuote?, now: Date = Date()
    ) -> Bool {
        visibility == .live && quote?.isUsable(now: now) == true
    }

    /// Human words for a server tip status, including the states no row
    /// can be in today. An unknown status is named as unknown, never
    /// dressed as success.
    static func activityLabel(serverStatus: String, received: Bool = false) -> String {
        switch serverStatus {
        case "pending_payment", "processing": "Processing"
        case "settled": received ? "Received" : "Sent"
        case "pending_payout": "Pending payout"
        case "paid_out": "Paid out"
        case "refunded": "Refunded"
        case "disputed": "Disputed"
        case "failed": "Failed — nothing charged"
        default: "Status not recognised"
        }
    }

    static func activityDetail(serverStatus: String) -> String {
        switch serverStatus {
        case "disputed":
            "The payments provider is handling a dispute on this tip. The amount is held by the provider while it decides; modula does not move money by hand."
        case "refunded":
            "This tip was refunded by the payments provider."
        case "failed":
            "This tip did not go through and nothing was charged."
        case "pending_payment", "processing":
            "The payments provider has not confirmed this tip yet. This receipt updates when it does."
        default:
            "This receipt shows exactly what the server sent."
        }
    }
}

/// Where a tip was started. Context only: a tip buys nothing, unlocks
/// nothing and attaches nothing public to a post or comment.
enum MoneyTipContext: Equatable, Sendable {
    case identity
    case post
    case comment

    var line: String? {
        switch self {
        case .identity: nil
        case .post: "For their post"
        case .comment: "For their comment"
        }
    }
}

/// Who a tip sheet is about, from the surface that already shows them.
struct MoneyTipRecipient: Identifiable, Equatable, Sendable {
    let handle: String
    let displayName: String
    let avatarURL: URL?
    /// Identity kind exactly as the server sent it, when the surface has
    /// one. Post and comment authors do not carry it, so none is invented.
    let identityKind: String?
    let context: MoneyTipContext

    var id: String { "\(context)-\(handle)" }

    var initials: String {
        let parts = displayName.split(separator: " ")
        if parts.count >= 2 {
            return String(parts[0].prefix(1) + parts[1].prefix(1)).uppercased()
        }
        return String(displayName.prefix(1)).uppercased()
    }

    /// Plain kind words for the kinds the app knows; anything else is
    /// left off rather than shown as a raw server token.
    var identityKindLabel: String? {
        switch identityKind?.lowercased() {
        case "person", "personal", "individual": "Person"
        case "creator": "Creator"
        case "company": "Company"
        case "page": "Page"
        case "organisation", "organization": "Organisation"
        default: nil
        }
    }
}
