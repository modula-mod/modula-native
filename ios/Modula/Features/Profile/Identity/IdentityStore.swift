import Foundation
import Observation

/// Identity ownership state for the signed-in account (identity-transfer
/// DESIGN.md §8): the account's identities, its incoming and historical
/// transfers, and every action on them. Joins the account-isolation reset
/// funnel via `resetForAccountChange()` — a switched account never sees
/// the previous account's identities, summaries or transfers.
@MainActor @Observable
final class IdentityStore {
    private(set) var identities: [OwnedIdentity] = []
    private(set) var transfers: [IdentityTransfer] = []
    private(set) var incomingTransfers: [IdentityTransfer] = []
    private(set) var summaries: [String: IdentitySummary] = [:]
    private(set) var isLoading = false
    private(set) var lastError: String?
    /// Error of the most recent action (create / initiate / accept / …),
    /// kept separate from `lastError` so a failed action does not blank
    /// the already-loaded lists behind a full-screen error.
    private(set) var actionError: String?

    @ObservationIgnored private let client: GreenfieldClient

    init(client: GreenfieldClient) {
        self.client = client
    }

    var incomingPendingCount: Int {
        incomingTransfers.filter(\.isPending).count
    }

    var primaryIdentity: OwnedIdentity? { identities.first(where: \.isPrimary) }
    var secondaryIdentities: [OwnedIdentity] { identities.filter { !$0.isPrimary } }

    // MARK: Loading

    func loadIfNeeded() async {
        guard identities.isEmpty, transfers.isEmpty, !isLoading else { return }
        await load()
    }

    func load() async {
        isLoading = true
        defer { isLoading = false }
        do {
            async let identitiesResult = client.listOwnIdentities()
            async let transfersResult = client.listIdentityTransfers()
            async let incomingResult = client.listIncomingIdentityTransfers()
            identities = try await identitiesResult
            transfers = try await transfersResult
            incomingTransfers = try await incomingResult
            lastError = nil
        } catch {
            lastError = Self.message(error, fallback: "Unable to load your identities.")
        }
    }

    @discardableResult
    func loadSummary(actorId: String) async -> IdentitySummary? {
        if let cached = summaries[actorId] { return cached }
        do {
            let summary = try await client.identitySummary(actorId: actorId)
            summaries[actorId] = summary
            return summary
        } catch {
            actionError = Self.message(error, fallback: "Unable to load what this identity holds.")
            return nil
        }
    }

    // MARK: Actions

    /// Creates a secondary identity. Returns the created identity, or nil
    /// with `actionError` set — including the server's handle-taken error,
    /// surfaced in plain words.
    @discardableResult
    func createIdentity(kind: String, handle: String, displayName: String, bio: String?) async -> OwnedIdentity? {
        do {
            let created = try await client.createIdentity(
                kind: kind, handle: handle, displayName: displayName, bio: bio
            )
            actionError = nil
            await load()
            return created
        } catch {
            actionError = Self.message(error, fallback: "Unable to create that identity.")
            return nil
        }
    }

    /// Initiates a transfer. Step-up errors are rethrown untouched so the
    /// view can run the step-up flow and retry — the store never swallows
    /// a `STEP_UP_REQUIRED` into a generic failure.
    @discardableResult
    func initiateTransfer(actorId: String, recipientHandle: String) async throws -> IdentityTransfer {
        do {
            let transfer = try await client.initiateIdentityTransfer(
                actorId: actorId, recipientHandle: recipientHandle
            )
            actionError = nil
            await load()
            return transfer
        } catch {
            if APIError.requiresStepUp(error) == nil {
                actionError = Self.message(error, fallback: "Unable to start that transfer.")
            }
            throw error
        }
    }

    /// Accepts an incoming transfer (step-up likewise rethrown).
    @discardableResult
    func acceptTransfer(transferId: String) async throws -> IdentityTransfer {
        do {
            let transfer = try await client.acceptIdentityTransfer(transferId: transferId)
            actionError = nil
            await load()
            return transfer
        } catch {
            if APIError.requiresStepUp(error) == nil {
                actionError = Self.message(error, fallback: "Unable to accept that transfer.")
            }
            throw error
        }
    }

    func declineTransfer(transferId: String) async {
        do {
            _ = try await client.declineIdentityTransfer(transferId: transferId)
            actionError = nil
            await load()
        } catch {
            actionError = Self.message(error, fallback: "Unable to decline that transfer.")
        }
    }

    func cancelTransfer(transferId: String) async {
        do {
            _ = try await client.cancelIdentityTransfer(transferId: transferId)
            actionError = nil
            await load()
        } catch {
            actionError = Self.message(error, fallback: "Unable to cancel that transfer.")
        }
    }

    func clearActionError() { actionError = nil }

    // MARK: Account isolation

    func resetForAccountChange() {
        identities = []
        transfers = []
        incomingTransfers = []
        summaries = [:]
        isLoading = false
        lastError = nil
        actionError = nil
    }

    // MARK: Errors

    static func message(_ error: Error, fallback: String) -> String {
        if case APIError.rejected(_, let code) = error {
            switch code {
            case "VALIDATION_FAILED": return "That didn't look right. Check it and try again."
            case "HANDLE_TAKEN", "HANDLE_IN_USE", "HANDLE_UNAVAILABLE":
                return "That handle is already taken. Choose another one."
            case "HANDLE_RESERVED": return "That handle is reserved. Choose another one."
            case "CONFLICT": return "That changed elsewhere. Reload and try again."
            case "NOT_FOUND": return "That isn't available."
            case "RATE_LIMITED": return "Too many attempts. Try again in a few minutes."
            case "UNAUTHENTICATED": return "Sign in again to continue."
            case "FORBIDDEN": return "This account can't do that."
            default: break
            }
        }
        if let apiError = error as? APIError {
            return apiError.userFacingMessage
        }
        return fallback
    }
}
