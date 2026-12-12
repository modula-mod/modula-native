import Foundation
import Observation

// MARK: - Moliboo Genesis store
//
// Server is the source of truth: after every write the returned companion
// replaces local state (no optimistic ownership — same rule as
// MolibooGameStore). The store never invents a companion: until the server
// returns one, `genesis` stays nil and the UI shows "not born yet" with a
// retry, never a locally fabricated Moliboo.
//
// Local completion flag (per account, UserDefaults, same pattern as
// `FirstRunCompletionStore` in AppGate.swift): records that this device has
// shown the reveal flow for this account. It is NOT the birth record — the
// birth record lives on the server. The flag exists so the reveal is not
// re-shown on every launch, and so a second device can skip the reveal when
// the server already has a named companion.
@MainActor @Observable
final class MolibooGenesisStore {
    private let api: MolibooGenesisAPI
    let accountID: String

    private(set) var genesis: MolibooGenesisCompanion?
    private(set) var certificates: [MolibooGenesisCertificate] = []
    private(set) var phase: MolibooGenesisLoadPhase = .idle
    private(set) var errorMessage: String?
    private(set) var busy = false

    init(client: GreenfieldClient, accountID: String) {
        self.api = MolibooGenesisAPI(client: client)
        self.accountID = accountID
    }

    /// The reveal flow is needed when the server has a companion that has
    /// not been through the reveal on this device, or when the companion
    /// exists but is still unnamed. Callers check the local completion flag
    /// first (cheap); this is the server check that decides the rest.
    var needsReveal: Bool {
        guard let genesis else { return false }
        return !MolibooGenesisCompletionStore().isComplete(accountID: accountID)
            || !genesis.isNamed
    }

    /// The one resident input resident surfaces read (A0 fix).
    var residentState: MolibooResidentState {
        .resolve(accountID: accountID, phase: phase, companion: genesis)
    }

    var persona: MolibooGenesisPersona? {
        genesis.flatMap(MolibooGenesisPersona.init(genesis:))
    }

    func load() async {
        guard phase != .loading else { return }
        phase = .loading
        errorMessage = nil
        do {
            genesis = try await api.genesis()
            phase = genesis == nil ? .notBorn : .loaded
        } catch {
            phase = .failed
            errorMessage = (error as? APIError)?.userFacingMessage ?? "Couldn’t reach Modula to meet your Moliboo."
        }
    }

    /// Names (or renames) the companion. Returns true on success; on
    /// failure `errorMessage` is set and the old name stands. Renaming never
    /// changes the registry ID, birth date or certificate — the store keeps
    /// the server-returned companion whole, so the certificate view always
    /// reads the live companion.
    @discardableResult
    func rename(_ name: String) async -> Bool {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 80 else {
            errorMessage = "Choose a name between 1 and 80 characters."
            return false
        }
        guard !busy else { return false }
        busy = true
        defer { busy = false }
        do {
            genesis = try await api.name(trimmed)
            errorMessage = nil
            return true
        } catch {
            errorMessage = (error as? APIError)?.userFacingMessage ?? "Couldn’t save that name. Try again."
            return false
        }
    }

    /// Presence S6: records the reveal on the server the first time
    /// this store's companion is actually shown in the reveal flow, so
    /// `revealed_at` is stamped (exactly once, server-side). Strictly
    /// best-effort and fire-and-forget from the UI: a failure leaves
    /// the flag unset so a later presentation retries, and nothing in
    /// the flow reads the stamp back or depends on it.
    private var revealRecorded = false

    func recordReveal() async {
        guard !revealRecorded, genesis != nil else { return }
        revealRecorded = true
        do {
            if let updated = try await api.reveal() {
                genesis = updated
            }
        } catch {
            revealRecorded = false
        }
    }

    func loadCertificates() async {
        do {
            certificates = try await api.certificates()
            errorMessage = nil
        } catch {
            errorMessage = (error as? APIError)?.userFacingMessage ?? "Couldn’t load your certificates."
        }
    }

    /// The origin (birth) certificate for this companion, when the Registry
    /// has issued one. Nil while it is still awaiting issue — the UI must
    /// say so, never render a fake certificate.
    var originCertificate: MolibooGenesisCertificate? {
        certificates.first { $0.isOriginCertificate && ($0.registryID == genesis?.registryID || $0.registryID.isEmpty) }
            ?? certificates.first(where: \.isOriginCertificate)
    }
}

enum MolibooGenesisLoadPhase: Equatable, Sendable {
    case idle
    case loading
    /// Server answered, but no companion exists for this account yet.
    case notBorn
    case loaded
    case failed
}

// MARK: - Local reveal-completion flag (device-local, per account)

/// Mirrors `FirstRunCompletionStore`: UserDefaults, per-account key, never
/// implies anything about the server-side birth record.
struct MolibooGenesisCompletionStore: Sendable {
    nonisolated(unsafe) private let defaults: UserDefaults
    private let prefix = "moliboo.genesis.completed.v1."

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func isComplete(accountID: String) -> Bool {
        guard !accountID.isEmpty else { return false }
        return defaults.bool(forKey: prefix + accountID)
    }

    func markComplete(accountID: String) {
        guard !accountID.isEmpty else { return }
        defaults.set(true, forKey: prefix + accountID)
    }

    func clear(accountID: String) {
        defaults.removeObject(forKey: prefix + accountID)
    }

    /// Account change: removes EVERY account's completion flag. The keys
    /// are per-account by construction, so without this the prefix family
    /// accumulates one entry per departed identity on the device.
    func removeAllCompletions() {
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(prefix) {
            defaults.removeObject(forKey: key)
        }
    }
}

// MARK: - Resident centre (A0 fix)
//
// The central, observable resident authority for surfaces that do not
// own a Genesis store (Home, Board, Quick Access, Moliboo settings).
// One server read per account, shared; `composer.mascot.kind` is never
// read here, so a catalogue preview cannot become the resident, and an
// absent record is signed-out / loading / not-born / failed, never Pip.
// World keeps its own store (certificates, rename) and adopts its
// result here so every surface agrees.
@MainActor @Observable
final class MolibooResidentCenter {
    static let shared = MolibooResidentCenter()
    private(set) var state: MolibooResidentState = .signedOut
    private(set) var accountID: String?
    private var store: MolibooGenesisStore?
    private var inFlight = false

    func load(client: GreenfieldClient, accountID: String?, force: Bool = false) async {
        guard let accountID, !accountID.isEmpty else { resetForAccountChange(); return }
        if self.accountID != accountID {
            self.accountID = accountID; store = nil; state = .loading
        }
        if state.isResident, !force { return }
        guard !inFlight else { return }
        inFlight = true; defer { inFlight = false }
        let store = self.store ?? MolibooGenesisStore(client: client, accountID: accountID)
        self.store = store
        if !state.isResident { state = .loading }
        await store.load()
        guard self.accountID == accountID else { return }
        state = store.residentState
    }

    func adopt(_ state: MolibooResidentState, accountID: String) {
        self.accountID = accountID
        self.state = state
    }

    func resetForAccountChange() {
        state = .signedOut; accountID = nil; store = nil; inFlight = false
    }
}
