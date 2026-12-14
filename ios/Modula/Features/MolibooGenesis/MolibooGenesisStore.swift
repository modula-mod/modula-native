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

    /// This store's own last server answer. Surfaces never read it
    /// directly: `genesis` below prefers the resident centre, because
    /// several stores exist at once (World, the reveal flow, Settings,
    /// the Genesis studio) and a name saved through one of them used
    /// to leave the others showing "Not named yet" until re-entry
    /// (Andrei's video, 2026-12-13).
    private var loadedGenesis: MolibooGenesisCompanion?

    /// The live companion: the centre's resident for this account
    /// when it has one (every load, rename and reveal adopts there,
    /// guarded by account and generation), else this store's own
    /// answer. Reading the centre here is what makes a rename land
    /// everywhere at once -- Home, composer, stickers, certificate,
    /// settings and the floating host all read one of the two.
    var genesis: MolibooGenesisCompanion? {
        let centre = MolibooResidentCenter.shared
        if centre.accountID == accountID, let resident = centre.state.companion {
            return resident
        }
        return loadedGenesis
    }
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

    /// This store's own result, for adoption only. Adopting
    /// `residentState` would re-adopt the centre's older resident
    /// over the answer that just arrived, since `genesis` prefers it.
    private var ownResidentState: MolibooResidentState {
        .resolve(accountID: accountID, phase: phase, companion: loadedGenesis)
    }

    var persona: MolibooGenesisPersona? {
        genesis.flatMap(MolibooGenesisPersona.init(genesis:))
    }

    func load() async {
        guard phase != .loading else { return }
        let token = MolibooResidentCenter.shared.adoptionToken(accountID: accountID)
        phase = .loading
        errorMessage = nil
        do {
            loadedGenesis = try await api.genesis()
            phase = loadedGenesis == nil ? .notBorn : .loaded
        } catch {
            phase = .failed
            errorMessage = (error as? APIError)?.userFacingMessage ?? "Couldn’t reach Modula to meet your Moliboo."
        }
        MolibooResidentCenter.shared.adoptFromStore(ownResidentState, accountID: accountID, token: token)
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
        let token = MolibooResidentCenter.shared.adoptionToken(accountID: accountID)
        busy = true
        defer { busy = false }
        do {
            loadedGenesis = try await api.name(trimmed)
            errorMessage = nil
            // A0 fix 2: every rename door (reveal, Genesis studio, World)
            // lands in the centre at once, so no surface keeps the old name.
            MolibooResidentCenter.shared.adoptFromStore(ownResidentState, accountID: accountID, token: token)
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
        let token = MolibooResidentCenter.shared.adoptionToken(accountID: accountID)
        revealRecorded = true
        do {
            if let updated = try await api.reveal() {
                loadedGenesis = updated
                MolibooResidentCenter.shared.adoptFromStore(ownResidentState, accountID: accountID, token: token)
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
    /// Bumped on every account activation and reset. An adoption or
    /// load only lands for the generation it started in, so a departed
    /// identity's late completion can never re-adopt its resident
    /// after sign-out (or into a later sign-in, even of itself).
    private var generation = 0
    private var inFlightGeneration: Int?
    private(set) var lastLoadedAt: Date?
    static let refreshInterval: TimeInterval = 60

    /// A resident is re-read, never pinned for the session: fresh inside
    /// the interval, stale after it. Failed always retries; force wins.
    static func shouldReload(state: MolibooResidentState, lastLoadedAt: Date?,
                             now: Date = Date(), force: Bool = false) -> Bool {
        if force { return true }
        switch state {
        case .signedOut, .loading, .failed: return true
        case .resident, .notBorn:
            guard let lastLoadedAt else { return true }
            return now.timeIntervalSince(lastLoadedAt) >= refreshInterval
        }
    }

    /// Binds the centre to an account synchronously (called from the
    /// account-change funnel before any load), so store results have a
    /// generation to be checked against from the first moment. A
    /// same-account revalidation changes nothing.
    func activate(accountID: String) {
        guard !accountID.isEmpty, self.accountID != accountID else { return }
        generation += 1
        self.accountID = accountID; store = nil; state = .loading
        lastLoadedAt = nil; inFlightGeneration = nil
    }

    /// The generation a store operation for this account may adopt
    /// into, captured BEFORE its await. Nil when the centre belongs to
    /// nobody or to someone else: such a result never lands.
    func adoptionToken(accountID: String) -> Int? {
        self.accountID == accountID ? generation : nil
    }

    /// Claims the one load slot for the current generation. A load for
    /// a new account is never blocked by the departed account's load
    /// still being in flight: activation moved the generation on.
    func beginLoad(accountID: String, force: Bool = false) -> Int? {
        activate(accountID: accountID)
        guard self.accountID == accountID,
              Self.shouldReload(state: state, lastLoadedAt: lastLoadedAt, force: force),
              inFlightGeneration != generation else { return nil }
        inFlightGeneration = generation
        return generation
    }

    func endLoad(token: Int) {
        if inFlightGeneration == token { inFlightGeneration = nil }
    }

    func load(client: GreenfieldClient, accountID: String?, force: Bool = false) async {
        guard let accountID, !accountID.isEmpty else { resetForAccountChange(); return }
        guard let token = beginLoad(accountID: accountID, force: force) else { return }
        defer { endLoad(token: token) }
        let store = self.store ?? MolibooGenesisStore(client: client, accountID: accountID)
        self.store = store
        if !state.isResident { state = .loading }
        await store.load()
        guard generation == token, self.accountID == accountID else { return }
        state = store.residentState
        lastLoadedAt = state == .failed ? nil : Date()
    }

    /// A Genesis store reporting its own result. Lands only for the
    /// account and generation the operation started in — never when
    /// the centre is signed out, never for a departed identity. There
    /// is no unguarded adoption door.
    func adoptFromStore(_ state: MolibooResidentState, accountID: String, token: Int?) {
        guard let token, token == generation, self.accountID == accountID else { return }
        self.state = state
        lastLoadedAt = state == .failed ? nil : Date()
    }

    func resetForAccountChange() {
        generation += 1
        state = .signedOut; accountID = nil; store = nil
        inFlightGeneration = nil; lastLoadedAt = nil
    }
}
