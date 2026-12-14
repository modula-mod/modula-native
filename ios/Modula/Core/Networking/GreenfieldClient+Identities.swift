import Foundation

/// Identity ownership transfer + profile badges (identity-transfer
/// DESIGN.md §§2/4/5/7/8): secondary identities owned by an account, the
/// recorded transfer ("deed") between accounts, and the additive `badges`
/// array on profile DTOs. Models are hand-written against the design's
/// fixed server contract, following `GreenfieldClient+Profiles.swift`
/// conventions: every call goes through `authenticatedJSON` and decodes
/// from `JSONValue`.
///
/// Contract (DESIGN.md §§3/4/7, task spec):
/// - `GET /v1/me/identities` — caller's identities, primary first.
/// - `POST /v1/me/identities` `{kind, handle, displayName, bio?}`.
/// - `GET /v1/me/identities/:actorId/summary` — what the identity holds.
/// - `POST /v1/me/identities/:actorId/transfers` `{recipientHandle}` —
///   step-up `identity_transfer_initiate`; a `STEP_UP_REQUIRED` error is
///   surfaced to the caller, which runs the existing step-up flow and
///   retries (the Security Center pattern).
/// - `GET /v1/me/identity-transfers` (all, both directions) and
///   `GET /v1/me/identity-transfers/incoming`.
/// - `POST /v1/me/identity-transfers/:transferId/accept` (step-up
///   `identity_transfer_accept`), `/decline`, `/cancel`.
/// - Profile DTOs gain `badges?: [{id, label, icon, kind}]` — additive and
///   optional; older payloads simply have no badges.

// MARK: - Profile badges (DESIGN §7)

/// One server-owned profile badge: an identity fact ("this identity is /
/// does X"), distinct from the P19 verification tiers. `icon` is a mark
/// string in the same vocabulary style as the P19 marks; the SF Symbol
/// mapping lives in `ProfileBadgeView`.
struct ProfileBadge: Equatable, Hashable, Sendable, Identifiable {
    var id: String
    var label: String
    var icon: String
    /// granted | earned
    var kind: String
    // Find 196 claim record, all optional: absent on older servers and
    // never filled with invented values. `description` is the definition's
    // current criteria, not an award-time snapshot; `expiresAt` is null
    // from the server because no expiry is stored.
    var description: String? = nil
    var awardedAt: String? = nil
    var issuerLabel: String? = nil
    var status: String? = nil
    var expiresAt: String? = nil

    /// A badge is tappable only when the server sent real details to show:
    /// non-empty current criteria and a readable award date.
    var hasClaimDetails: Bool {
        guard let description,
              !description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let awardedAt, ModulaISODate.parse(awardedAt) != nil
        else { return false }
        return true
    }

    static func from(_ value: JSONValue) -> ProfileBadge? {
        guard let id = value["id"]?.string, let label = value["label"]?.string else { return nil }
        return ProfileBadge(
            id: id,
            label: label,
            icon: value["icon"]?.string ?? "",
            kind: value["kind"]?.string ?? "granted",
            description: value["description"]?.string,
            awardedAt: value["awardedAt"]?.string,
            issuerLabel: value["issuerLabel"]?.string,
            status: value["status"]?.string,
            expiresAt: value["expiresAt"]?.string
        )
    }

    /// Decodes the additive `badges` array of a profile/author payload.
    /// Absent on older payloads — an absent array is an empty list, never
    /// an error.
    static func decodeList(_ value: JSONValue?) -> [ProfileBadge] {
        (value?.array ?? []).compactMap(ProfileBadge.from)
    }
}

// MARK: - Identity DTOs (DESIGN §§2/3)

/// One identity owned by the caller's account. The primary personal
/// identity is never transferable (§2); company/brand identities
/// (`organisation`, `team`) and other secondaries are.
struct OwnedIdentity: Equatable, Sendable, Identifiable {
    var actorId: String
    var profileId: String?
    var handle: String
    var displayName: String
    /// person | organisation | team | service
    var kind: String
    var isPrimary: Bool
    var transferable: Bool
    /// Absent when the read did not send them -- `GET /v1/me/identities`
    /// sends neither, and defaulting both to 0 printed a fabricated
    /// "0 followers · 0 posts" under every secondary identity.
    var followerCount: Int?
    var postCount: Int?

    var id: String { actorId }

    static func from(_ value: JSONValue) -> OwnedIdentity? {
        guard let actorId = value["actorId"]?.string else { return nil }
        return OwnedIdentity(
            actorId: actorId,
            profileId: value["profileId"]?.string,
            handle: value["handle"]?.string ?? "",
            displayName: value["displayName"]?.string ?? value["handle"]?.string ?? "",
            // Absent is unknown, never a person (IdentityKind).
            kind: value["kind"]?.string ?? "",
            isPrimary: value["isPrimary"]?.bool ?? false,
            transferable: value["transferable"]?.bool ?? false,
            followerCount: value["followerCount"]?.int,
            postCount: value["postCount"]?.int
        )
    }
}

/// The counts of what an identity holds — the "moves" side of a transfer
/// summary (DESIGN §5 step 7).
struct IdentityMoveCounts: Equatable, Sendable {
    var followers: Int?
    var following: Int?
    var posts: Int?
    var communities: Int?
    var channels: Int?
    var publishers: Int?

    /// Tolerant decode: the summary endpoint and the transfer snapshot name
    /// the same counts; both the `followerCount`-style keys and the plain
    /// nouns are accepted so a naming drift on one side cannot zero the
    /// screen.
    static func from(_ value: JSONValue?) -> IdentityMoveCounts {
        guard let value else { return IdentityMoveCounts() }
        return IdentityMoveCounts(
            followers: value["followers"]?.int ?? value["followerCount"]?.int,
            following: value["following"]?.int ?? value["followingCount"]?.int,
            posts: value["posts"]?.int ?? value["postCount"]?.int,
            communities: value["communities"]?.int ?? value["communityCount"]?.int,
            channels: value["channels"]?.int ?? value["channelCount"]?.int ?? value["broadcastChannels"]?.int,
            publishers: value["publishers"]?.int ?? value["publisherCount"]?.int
        )
    }

    var isEmpty: Bool {
        followers == nil && following == nil && posts == nil
            && communities == nil && channels == nil && publishers == nil
    }
}

/// `GET /v1/me/identities/:actorId/summary`: what the identity holds, plus
/// the explicit list of what a transfer does NOT move (DESIGN §5).
struct IdentitySummary: Equatable, Sendable {
    var moves: IdentityMoveCounts
    var doesNotMove: [String]

    static func from(_ value: JSONValue) -> IdentitySummary {
        let countsSource = value["moves"] ?? value["counts"] ?? value
        let notMoved = value["notMoved"] ?? value["doesNotMove"]
        return IdentitySummary(
            moves: IdentityMoveCounts.from(countsSource),
            doesNotMove: (notMoved?.array ?? []).compactMap(\.string)
        )
    }
}

// MARK: - Transfer DTOs (DESIGN §4)

/// One identity transfer — while pending it is the offer; once completed
/// the row is the deed, viewable by both parties.
struct IdentityTransfer: Equatable, Sendable, Identifiable {
    var transferId: String
    var identityActorId: String?
    var identityHandle: String
    var identityDisplayName: String
    var fromHandle: String
    var toHandle: String
    /// pending | accepted | declined | cancelled | expired
    var state: String
    var summary: IdentitySummary
    var initiatedAt: String?
    var expiresAt: String?
    var completedAt: String?

    var id: String { transferId }
    var isPending: Bool { state == "pending" }

    static func from(_ value: JSONValue) -> IdentityTransfer? {
        guard let transferId = value["transferId"]?.string ?? value["id"]?.string else { return nil }
        let identity = value["identity"]
        let summaryValue = value["summary"]
        let summary: IdentitySummary = {
            guard let summaryValue else { return IdentitySummary(moves: IdentityMoveCounts(), doesNotMove: []) }
            // Transfer snapshots name the negative list `doesNotMove`;
            // IdentitySummary.from already accepts both spellings.
            return IdentitySummary.from(summaryValue)
        }()
        return IdentityTransfer(
            transferId: transferId,
            identityActorId: identity?["actorId"]?.string,
            identityHandle: identity?["handle"]?.string ?? "",
            identityDisplayName: identity?["displayName"]?.string ?? identity?["handle"]?.string ?? "",
            fromHandle: value["fromHandle"]?.string ?? "",
            toHandle: value["toHandle"]?.string ?? "",
            state: value["state"]?.string ?? "pending",
            summary: summary,
            initiatedAt: value["initiatedAt"]?.string,
            expiresAt: value["expiresAt"]?.string,
            completedAt: value["completedAt"]?.string
        )
    }

    static func decodeList(_ value: JSONValue?) -> [IdentityTransfer] {
        (value?.array ?? []).compactMap(IdentityTransfer.from)
    }
}

// MARK: - Endpoints

extension GreenfieldClient {
    private static func identityPathComponent(_ raw: String) -> String {
        raw.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? raw
    }

    /// The caller's identities, primary first (DESIGN §3).
    func listOwnIdentities() async throws -> [OwnedIdentity] {
        let value = try await authenticatedJSON("GET", path: "/v1/me/identities")
        return (value["identities"]?.array ?? value.array ?? []).compactMap(OwnedIdentity.from)
    }

    /// Creates a secondary company identity (`organisation` | `team`).
    /// Handle failures come back as server errors and are surfaced as-is.
    func createIdentity(kind: String, handle: String, displayName: String, bio: String?) async throws -> OwnedIdentity {
        var body: [String: JSONValue] = [
            "kind": .string(kind),
            "handle": .string(handle),
            "displayName": .string(displayName),
        ]
        if let bio, !bio.isEmpty { body["bio"] = .string(bio) }
        let value = try await authenticatedJSON("POST", path: "/v1/me/identities", body: .object(body))
        let payload = value["identity"] ?? value
        guard let identity = OwnedIdentity.from(payload) else { throw APIError.invalidResponse }
        return identity
    }

    /// What the identity holds — the transfer flow's summary screen data.
    func identitySummary(actorId: String) async throws -> IdentitySummary {
        let value = try await authenticatedJSON(
            "GET", path: "/v1/me/identities/\(Self.identityPathComponent(actorId))/summary"
        )
        return IdentitySummary.from(value["summary"] ?? value)
    }

    /// Initiates a transfer to the account behind `recipientHandle`.
    /// Step-up enforced by the server: on `STEP_UP_REQUIRED` this throws
    /// `APIError.stepUpRequired` and the caller retries after the step-up
    /// flow, exactly like account export / the Security Center.
    func initiateIdentityTransfer(actorId: String, recipientHandle: String) async throws -> IdentityTransfer {
        let value = try await authenticatedJSON(
            "POST",
            path: "/v1/me/identities/\(Self.identityPathComponent(actorId))/transfers",
            body: .object(["recipientHandle": .string(recipientHandle)])
        )
        let payload = value["transfer"] ?? value
        guard let transfer = IdentityTransfer.from(payload) else { throw APIError.invalidResponse }
        return transfer
    }

    /// All of the caller's transfers, both directions — the deeds list.
    func listIdentityTransfers() async throws -> [IdentityTransfer] {
        let value = try await authenticatedJSON("GET", path: "/v1/me/identity-transfers")
        return IdentityTransfer.decodeList(value["transfers"] ?? value)
    }

    /// Transfers addressed to the caller, awaiting their decision.
    func listIncomingIdentityTransfers() async throws -> [IdentityTransfer] {
        let value = try await authenticatedJSON("GET", path: "/v1/me/identity-transfers/incoming")
        return IdentityTransfer.decodeList(value["transfers"] ?? value)
    }

    /// Accepts a pending transfer. Step-up enforced by the server (see
    /// `initiateIdentityTransfer`). Final once accepted — no undo (§4).
    func acceptIdentityTransfer(transferId: String) async throws -> IdentityTransfer {
        let value = try await authenticatedJSON(
            "POST", path: "/v1/me/identity-transfers/\(Self.identityPathComponent(transferId))/accept"
        )
        let payload = value["transfer"] ?? value
        guard let transfer = IdentityTransfer.from(payload) else { throw APIError.invalidResponse }
        return transfer
    }

    /// Declines a pending transfer. No step-up: refusing is safe (§4).
    func declineIdentityTransfer(transferId: String) async throws -> IdentityTransfer {
        let value = try await authenticatedJSON(
            "POST", path: "/v1/me/identity-transfers/\(Self.identityPathComponent(transferId))/decline"
        )
        let payload = value["transfer"] ?? value
        guard let transfer = IdentityTransfer.from(payload) else { throw APIError.invalidResponse }
        return transfer
    }

    /// Cancels a pending transfer the caller initiated.
    func cancelIdentityTransfer(transferId: String) async throws -> IdentityTransfer {
        let value = try await authenticatedJSON(
            "POST", path: "/v1/me/identity-transfers/\(Self.identityPathComponent(transferId))/cancel"
        )
        let payload = value["transfer"] ?? value
        guard let transfer = IdentityTransfer.from(payload) else { throw APIError.invalidResponse }
        return transfer
    }
}
