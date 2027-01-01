import Foundation
import SwiftUI

// MARK: - Doors (server migration 187, Matei's ideas Moliboo 1)
//
// What your Moliboo may bring up, per structured source that exists:
// goals, care and personal memory. The server is the authority and
// audits every evaluation content-free; this file asks it, caches the
// last server-confirmed states for the synchronous on-device retrieval
// path, and renders the settings rows.
//
// Fail closed, with no exceptions invented on the client: an absent,
// unknown, malformed or unconfirmed state is CLOSED. A door opens only
// on a state this server actually returned for this account. Until the
// Doors routes are deployed that means goals, care and personal memory
// stay out of greetings and companion retrieval, and Settings says the
// feature is not available on this server yet -- never a local toggle
// or a row of fabricated "Open" states pretending the server agreed.
//
// A closed door hides a subject from the companion, never from its
// owner: the memory centre, sync and export do not consult doors.
// There are no topic doors -- nothing tags a memory with a topic, and
// guessing from words would leak.

enum MolibooDoorDomain: String, CaseIterable, Sendable {
    case goals, care
    case personalMemory = "personal_memory"

    var title: String {
        switch self {
        case .goals: "Goals"
        case .care: "Care"
        case .personalMemory: "Personal memory"
        }
    }
    var detail: String {
        switch self {
        case .goals: "Deadlines, progress and streaks in the greeting"
        case .care: "Care days and bond milestones in the greeting"
        case .personalMemory: "Remembered things in conversation"
        }
    }
}

enum MolibooDoorState: String, CaseIterable, Sendable {
    case open
    case askFirst = "ask_first"
    case never

    var title: String {
        switch self {
        case .open: "Open"
        case .askFirst: "Ask first"
        case .never: "Never mention"
        }
    }
}

/// What a consumer may do, exactly as the server answers it.
enum MolibooDoorAccess: String, Sendable {
    case allowed
    case promptedOnly = "prompted_only"
    case denied
}

/// Why the door is being asked about. The server audits the purpose;
/// the client also uses it to refuse a decision whose access does not
/// match its state (a "never" door answering "allowed" is not a door
/// opening, it is a response that cannot be trusted).
enum MolibooDoorPurpose: String, Sendable {
    case greeting, proactive, retrieval

    /// The one access a state may honestly produce for this purpose,
    /// mirroring the server rule: proactive purposes may use only an
    /// open door; retrieval may use open freely, ask-first only for
    /// what the person actually asked about, and never not at all.
    func access(for state: MolibooDoorState) -> MolibooDoorAccess {
        switch (self, state) {
        case (_, .open): .allowed
        case (.retrieval, .askFirst): .promptedOnly
        case (.greeting, .askFirst), (.proactive, .askFirst), (_, .never): .denied
        }
    }
}

/// Last server-confirmed door states, for the synchronous retrieval
/// path and for a greeting whose evaluation cannot reach the server.
///
/// Absent is closed. So is anything this build does not recognise: an
/// unknown domain, an unknown state, a value without a readable
/// confirmation time, or a stored value that is not a plain string
/// dictionary all read as no confirmed state at all. So is STALE:
/// every state carries the time the server confirmed it, and a
/// confirmation older than `confirmationTTL` (or dated in the future)
/// reads as closed, so a door closed elsewhere can never stay
/// stale-open on this device indefinitely. Retrieval refreshes a
/// stale personal-memory door from the server before it reads memory
/// (`refreshPersonalMemoryIfStale`); if that refresh cannot confirm
/// a state, the door stays closed. Only a validated server response
/// writes here, and the central account purge
/// (`AccountScopedDefaultsPurge`) removes the single key -- states and
/// their confirmation times together -- on every sign-out and account
/// switch, so one account's doors can never govern -- or open -- the
/// next account's companion.
enum MolibooDoorsCache {
    static let defaultsKey = "moliboo.doors.states.v1"
    /// How long a server confirmation may govern this device without
    /// being re-asked. Short enough that a door closed elsewhere
    /// closes here within minutes even offline; retrieval re-asks
    /// before use, so an online device never waits this long.
    static let confirmationTTL: TimeInterval = 15 * 60

    private struct Entry {
        var state: MolibooDoorState
        var confirmedAt: Date
    }

    /// Fresh entries only: a stale, future-dated or unreadable entry
    /// is not an entry, so no caller can forget the expiry.
    private static func entries(
        defaults: UserDefaults, now: Date
    ) -> [MolibooDoorDomain: Entry] {
        // A value that is not exactly [String: String] is unknown, and
        // unknown is closed -- not partially salvaged.
        guard let raw = defaults.dictionary(forKey: defaultsKey) as? [String: String] else { return [:] }
        var entries: [MolibooDoorDomain: Entry] = [:]
        for (domain, value) in raw {
            // "state|confirmedAtEpoch" -- a bare state with no
            // confirmation time (including anything an older build
            // wrote) confirms nothing.
            let parts = value.split(separator: "|", omittingEmptySubsequences: false)
            guard parts.count == 2,
                  let domain = MolibooDoorDomain(rawValue: domain),
                  let state = MolibooDoorState(rawValue: String(parts[0])),
                  let epoch = TimeInterval(String(parts[1])), epoch.isFinite
            else { continue }
            let confirmedAt = Date(timeIntervalSince1970: epoch)
            let age = now.timeIntervalSince(confirmedAt)
            guard age >= 0, age <= confirmationTTL else { continue }
            entries[domain] = Entry(state: state, confirmedAt: confirmedAt)
        }
        return entries
    }

    static func states(
        defaults: UserDefaults = .standard, now: Date = Date()
    ) -> [MolibooDoorDomain: MolibooDoorState] {
        entries(defaults: defaults, now: now).mapValues(\.state)
    }

    /// The freshly confirmed state, or nil when the server has not
    /// confirmed one within the TTL. Callers must not substitute a
    /// default: nil is closed.
    static func state(
        _ domain: MolibooDoorDomain, defaults: UserDefaults = .standard,
        now: Date = Date()
    ) -> MolibooDoorState? {
        states(defaults: defaults, now: now)[domain]
    }

    static func access(
        _ domain: MolibooDoorDomain, purpose: MolibooDoorPurpose,
        defaults: UserDefaults = .standard, now: Date = Date()
    ) -> MolibooDoorAccess {
        guard let state = state(domain, defaults: defaults, now: now) else { return .denied }
        return purpose.access(for: state)
    }

    static func retrievalAccess(
        _ domain: MolibooDoorDomain, defaults: UserDefaults = .standard,
        now: Date = Date()
    ) -> MolibooDoorAccess {
        access(domain, purpose: .retrieval, defaults: defaults, now: now)
    }

    static func proactiveAccess(
        _ domain: MolibooDoorDomain, defaults: UserDefaults = .standard,
        now: Date = Date()
    ) -> MolibooDoorAccess {
        access(domain, purpose: .proactive, defaults: defaults, now: now)
    }

    /// A complete, validated server answer replaces the cache whole:
    /// a domain the server no longer confirms does not linger open.
    static func replaceAll(
        _ states: [MolibooDoorDomain: MolibooDoorState],
        defaults: UserDefaults = .standard, now: Date = Date()
    ) {
        save(states.mapValues { Entry(state: $0, confirmedAt: now) }, defaults: defaults)
    }

    /// A partial evaluation updates the domains it honestly answered
    /// and evicts the ones it did not (missing, conflicting or
    /// inconsistent), so an untrusted answer closes a door rather
    /// than leaving a stale open state in charge. Untouched domains
    /// keep their own confirmation time -- an answer about goals
    /// never extends personal memory's TTL -- and stale ones are
    /// dropped rather than re-stamped.
    static func apply(
        _ updates: [MolibooDoorDomain: MolibooDoorState],
        evicting untrusted: Set<MolibooDoorDomain>,
        defaults: UserDefaults = .standard, now: Date = Date()
    ) {
        var current = entries(defaults: defaults, now: now)
        for domain in untrusted { current[domain] = nil }
        for (domain, state) in updates where !untrusted.contains(domain) {
            current[domain] = Entry(state: state, confirmedAt: now)
        }
        save(current, defaults: defaults)
    }

    static func purgeForAccountChange(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: defaultsKey)
    }

    private static func save(_ entries: [MolibooDoorDomain: Entry], defaults: UserDefaults) {
        guard !entries.isEmpty else {
            defaults.removeObject(forKey: defaultsKey)
            return
        }
        var raw: [String: String] = [:]
        for (domain, entry) in entries {
            raw[domain.rawValue] =
                "\(entry.state.rawValue)|\(entry.confirmedAt.timeIntervalSince1970)"
        }
        defaults.set(raw, forKey: defaultsKey)
    }
}

/// What a doors failure was, for the two decisions that depend on it:
/// only an ordinary connectivity failure may fall back to a fresh
/// cached confirmation, and an account change or an authentication
/// failure aborts the consumer outright. A rejection, a missing route
/// or an unreadable answer is the server (or its absence) speaking --
/// never a reason to reopen a cached door.
enum MolibooDoorsFailure: Equatable, Sendable {
    case connectivity, accountChanged, authentication, cancelled, other

    static func classify(_ error: Error) -> MolibooDoorsFailure {
        if error is CancellationError || (error as? URLError)?.code == .cancelled {
            return .cancelled
        }
        if GreenfieldClient.isConnectivityFailure(error) { return .connectivity }
        guard let api = error as? APIError else { return .other }
        switch api {
        case .accountChanged: return .accountChanged
        case .unauthenticated, .stepUpRequired: return .authentication
        case .rejected(let status, _), .reasonRejected(let status, _, _),
             .dependencyRejected(let status, _, _):
            return status == 401 || status == 403 ? .authentication : .other
        default: return .other
        }
    }
}

/// Failure copy that cannot contradict the cache: "stay closed" is
/// said only when no fresh confirmation is in force. While one is,
/// Settings says plainly that the last confirmed doors still govern
/// until they expire -- without inventing rows for them.
enum MolibooDoorsFailureCopy {
    static let accountChanged =
        "The account changed, so no doors are shown. Retry to load this account's doors."

    static func failure(hasFreshConfirmedDoors: Bool) -> String {
        hasFreshConfirmedDoors
            ? "Doors could not be reached. The last doors the server confirmed remain in force until that confirmation expires; any door without a recent confirmation stays closed."
            : "Doors could not be reached, and no recent server confirmation is in force, so they stay closed."
    }
}

/// What a Settings failure may do to the rows on screen.
///
/// The API layer re-checks its binding before every cache mutation,
/// but a generic error -- connectivity, an ordinary rejection -- can
/// still land after an account switch without ever becoming
/// `accountChanged`: the client epoch-checks success and its own
/// auth paths, not every send error. So Settings captures its binding
/// before load and save, passes it as `expectedBinding`, and
/// re-checks it in the catch before anything else. A stale binding
/// reads no cache at all (`cached` is not even called) and shows no
/// rows: the cache by then is the next account's, and the rows were
/// the departing one's.
///
/// A complete cache is not proof of the displayed rows either --
/// another refresh may have confirmed different states meanwhile.
/// Rows are retained only when the fresh cache equals them exactly,
/// complete list for complete list; anything else is a plain failure
/// whose copy follows whether a fresh confirmation is in force.
enum MolibooDoorsSettingsFailureOutcome: Equatable, Sendable {
    case accountChanged
    case cancelled
    case unavailable
    case retainDisplayedRows
    case failed(hasFreshConfirmedDoors: Bool)
}

enum MolibooDoorsSettingsFailurePolicy {
    static func outcome(
        error: Error,
        bindingIsCurrent: Bool,
        displayed: [MolibooDoorDomain: MolibooDoorState]?,
        cached: () -> [MolibooDoorDomain: MolibooDoorState]
    ) -> MolibooDoorsSettingsFailureOutcome {
        // Before the error is even classified, and before the cache
        // is read: a late error under a departed account decides
        // nothing about this account's screen.
        guard bindingIsCurrent else { return .accountChanged }
        if let api = error as? APIError, case .routeNotFound = api {
            return .unavailable
        }
        let failure = MolibooDoorsFailure.classify(error)
        if failure == .accountChanged { return .accountChanged }
        // A cancelled load has no rows to protect and its view is
        // usually gone; a cancelled save must prove its rows like
        // any other failure before keeping them.
        if failure == .cancelled, displayed == nil { return .cancelled }
        let fresh = cached()
        if let displayed,
           displayed.count == MolibooDoorDomain.allCases.count,
           fresh == displayed {
            return .retainDisplayedRows
        }
        return .failed(hasFreshConfirmedDoors: !fresh.isEmpty)
    }
}

// MARK: - Wire validation

/// One evaluated answer: access for every requested domain (denied
/// wherever the answer was not trustworthy), the states that may be
/// cached, and the domains whose cached state must be evicted.
struct MolibooDoorEvaluation: Equatable, Sendable {
    var access: [MolibooDoorDomain: MolibooDoorAccess]
    var confirmedStates: [MolibooDoorDomain: MolibooDoorState]
    var untrusted: Set<MolibooDoorDomain>
}

/// Parsing that can neither crash nor invent. Duplicate rows are
/// deduped when they agree and distrusted when they conflict -- the
/// previous `Dictionary(uniqueKeysWithValues:)` trapped on any repeat
/// and a "last row wins" rule would let a stray row open a door.
enum MolibooDoorsWire {

    /// The complete doors list, or nil. Every known domain must be
    /// present exactly once in effect: a missing domain, an unknown
    /// domain or state, a malformed row or conflicting duplicates
    /// make the whole answer untrusted, because Settings must never
    /// fill a gap with a guessed state.
    static func completeStates(rows: [JSONValue]) -> [MolibooDoorDomain: MolibooDoorState]? {
        var states: [MolibooDoorDomain: MolibooDoorState] = [:]
        for row in rows {
            guard let domain = row["domain"]?.string.flatMap(MolibooDoorDomain.init(rawValue:)),
                  let state = row["state"]?.string.flatMap(MolibooDoorState.init(rawValue:))
            else { return nil }
            if let existing = states[domain], existing != state { return nil }
            states[domain] = state
        }
        guard MolibooDoorDomain.allCases.allSatisfy({ states[$0] != nil }) else { return nil }
        return states
    }

    /// An evaluation for exactly the domains asked about. A row for a
    /// domain nobody asked about, or one this build cannot read,
    /// distrusts the whole answer. Within a readable answer, each
    /// domain stands on its own: missing, conflicting or
    /// state-inconsistent is denied and evicted, the rest stand.
    static func evaluation(
        rows: [JSONValue], purpose: MolibooDoorPurpose, requested: [MolibooDoorDomain]
    ) -> MolibooDoorEvaluation {
        var ordered: [MolibooDoorDomain] = []
        for domain in requested where !ordered.contains(domain) { ordered.append(domain) }
        let asked = Set(ordered)
        func distrustAll() -> MolibooDoorEvaluation {
            var denied: [MolibooDoorDomain: MolibooDoorAccess] = [:]
            for domain in ordered { denied[domain] = .denied }
            return MolibooDoorEvaluation(access: denied, confirmedStates: [:], untrusted: asked)
        }

        var seen: [MolibooDoorDomain: (state: MolibooDoorState, access: MolibooDoorAccess)] = [:]
        var conflicting: Set<MolibooDoorDomain> = []
        for row in rows {
            guard let domain = row["domain"]?.string.flatMap(MolibooDoorDomain.init(rawValue:)),
                  let state = row["state"]?.string.flatMap(MolibooDoorState.init(rawValue:)),
                  let access = row["access"]?.string.flatMap(MolibooDoorAccess.init(rawValue:)),
                  asked.contains(domain)
            else { return distrustAll() }
            guard access == purpose.access(for: state) else {
                conflicting.insert(domain)
                continue
            }
            if let existing = seen[domain], existing.state != state || existing.access != access {
                conflicting.insert(domain)
            } else {
                seen[domain] = (state, access)
            }
        }

        var result = MolibooDoorEvaluation(access: [:], confirmedStates: [:], untrusted: [])
        for domain in ordered {
            if let decision = seen[domain], !conflicting.contains(domain) {
                result.access[domain] = decision.access
                result.confirmedStates[domain] = decision.state
            } else {
                result.access[domain] = .denied
                result.untrusted.insert(domain)
            }
        }
        return result
    }
}

// MARK: - Server

struct MolibooDoorsAPI: Sendable {
    let client: GreenfieldClient

    /// The complete server-confirmed list. Throws `routeNotFound`
    /// while the Doors routes are not deployed, and
    /// `invalidResponse` for an answer that is not the complete list;
    /// both clear the cache first, so neither a missing route nor a
    /// malformed answer leaves a stale door open. A plain network
    /// failure keeps the last confirmed states until their TTL
    /// expires: offline is not the server changing its mind, but it
    /// is not a fresh confirmation either.
    func doors(
        expectedBinding: GreenfieldClient.AccountBinding? = nil
    ) async throws -> [MolibooDoorDomain: MolibooDoorState] {
        let binding = try await requireBinding(expectedBinding)
        let value: JSONValue
        do {
            value = try await client.authenticatedJSON(
                "GET", path: "/v1/me/moliboo/doors",
                coalesceGET: false, expectedAccount: binding)
        } catch APIError.routeNotFound {
            // The client epoch-checks success, not this error: a
            // request started under the departing account must not
            // clear the new account's cache when it lands late.
            try await requireCurrent(binding)
            MolibooDoorsCache.purgeForAccountChange()
            throw APIError.routeNotFound
        }
        guard let rows = value["doors"]?.array,
              let states = MolibooDoorsWire.completeStates(rows: rows)
        else {
            try await requireCurrent(binding)
            MolibooDoorsCache.purgeForAccountChange()
            throw APIError.invalidResponse
        }
        try await requireCurrent(binding)
        MolibooDoorsCache.replaceAll(states)
        return states
    }

    /// Set one door and return the complete list the server answered
    /// with -- the row moves only to a state the server confirmed,
    /// and an answer confirming something else is not trusted.
    @discardableResult
    func set(
        _ domain: MolibooDoorDomain, to state: MolibooDoorState,
        expectedBinding: GreenfieldClient.AccountBinding? = nil
    ) async throws -> [MolibooDoorDomain: MolibooDoorState] {
        let binding = try await requireBinding(expectedBinding)
        let value: JSONValue
        do {
            value = try await client.authenticatedJSON(
                "PUT", path: "/v1/me/moliboo/doors/\(domain.rawValue)",
                body: .object(["state": .string(state.rawValue)]),
                expectedAccount: binding)
        } catch APIError.routeNotFound {
            // The client epoch-checks success, not this error: a
            // request started under the departing account must not
            // clear the new account's cache when it lands late.
            try await requireCurrent(binding)
            MolibooDoorsCache.purgeForAccountChange()
            throw APIError.routeNotFound
        }
        guard let rows = value["doors"]?.array,
              let states = MolibooDoorsWire.completeStates(rows: rows),
              states[domain] == state
        else {
            try await requireCurrent(binding)
            MolibooDoorsCache.purgeForAccountChange()
            throw APIError.invalidResponse
        }
        try await requireCurrent(binding)
        MolibooDoorsCache.replaceAll(states)
        return states
    }

    /// The audited policy ask. Every requested domain is answered:
    /// denied wherever the response was missing, conflicting or
    /// inconsistent, with that domain's cached state evicted. A
    /// missing route or an unreadable envelope closes the requested
    /// domains before throwing, so a caller's cache fallback cannot
    /// reopen them; a plain network failure leaves a still-fresh
    /// confirmation to fall back to, and nothing else.
    func evaluate(
        purpose: MolibooDoorPurpose, domains: [MolibooDoorDomain],
        expectedBinding: GreenfieldClient.AccountBinding? = nil
    ) async throws -> [MolibooDoorDomain: MolibooDoorAccess] {
        let binding = try await requireBinding(expectedBinding)
        let value: JSONValue
        do {
            value = try await client.authenticatedJSON(
                "POST", path: "/v1/me/moliboo/doors/evaluate",
                body: .object([
                    "purpose": .string(purpose.rawValue),
                    "domains": .array(domains.map { .string($0.rawValue) }),
                ]),
                expectedAccount: binding)
        } catch APIError.routeNotFound {
            try await requireCurrent(binding)
            MolibooDoorsCache.apply([:], evicting: Set(domains))
            throw APIError.routeNotFound
        }
        guard value["purpose"]?.string == purpose.rawValue,
              let rows = value["decisions"]?.array
        else {
            try await requireCurrent(binding)
            MolibooDoorsCache.apply([:], evicting: Set(domains))
            throw APIError.invalidResponse
        }
        let evaluation = MolibooDoorsWire.evaluation(rows: rows, purpose: purpose, requested: domains)
        try await requireCurrent(binding)
        MolibooDoorsCache.apply(evaluation.confirmedStates, evicting: evaluation.untrusted)
        return evaluation.access
    }

    /// The bounded personal-memory refresh, called before every
    /// Personal retrieval: a fresh confirmation is left alone, a
    /// stale or absent one is re-asked of the server (audited, as a
    /// retrieval evaluation). Every failure -- offline, rejected,
    /// undeployed, account changed -- leaves the door exactly as the
    /// cache reads it: closed, because stale and absent are closed
    /// and `evaluate` re-checks the account binding before any cache
    /// mutation. There is no fallback here to get wrong.
    func refreshPersonalMemoryIfStale(now: Date = Date()) async {
        guard let binding = await client.currentAccountBinding(),
              MolibooDoorsCache.state(.personalMemory, now: now) == nil
        else { return }
        _ = try? await evaluate(
            purpose: .retrieval, domains: [.personalMemory], expectedBinding: binding)
    }

    /// Doors are one account's policy. Binding every request -- and
    /// re-checking before EVERY cache mutation, purges and evictions
    /// on error paths included -- means an answer asked for under one
    /// account can never be cached for the next one, or clear the
    /// next one's cache, because it landed after a switch. A caller
    /// that captured its binding earlier (the greeting, before it
    /// read anything) passes it in, so the whole flow is one account.
    private func requireBinding(
        _ expected: GreenfieldClient.AccountBinding?
    ) async throws -> GreenfieldClient.AccountBinding {
        if let expected {
            try await requireCurrent(expected)
            return expected
        }
        guard let binding = await client.currentAccountBinding() else {
            throw APIError.unauthenticated
        }
        return binding
    }

    private func requireCurrent(_ binding: GreenfieldClient.AccountBinding) async throws {
        guard await client.isCurrent(binding) else { throw APIError.accountChanged }
    }
}

// MARK: - Settings rows

/// Doors in Settings -> Moliboo. Honest states only: loading, the
/// complete list the server confirmed, "not available on this server
/// yet" while the routes are undeployed, or a plain failure with
/// retry. There is no local state to toggle and no default row: if
/// the server has not answered, there is nothing to show but that.
struct MolibooDoorsSettingsSection: View {
    @Environment(AppEnvironment.self) private var app

    private enum Phase: Equatable {
        case loading
        case unavailable
        case failed(String)
        case loaded([MolibooDoorDomain: MolibooDoorState])
    }

    @State private var phase: Phase = .loading
    @State private var saving: MolibooDoorDomain?
    @State private var saveFailed = false

    var body: some View {
        SettingsGroup(
            title: "Doors",
            subtitle: "What your Moliboo may bring up. Ask first means only when you raise it; never mention keeps it out of greetings and conversation. Your own memory centre and export always show everything."
        ) {
            SettingsToggleCard {
                switch phase {
                case .loaded(let states):
                    ForEach(MolibooDoorDomain.allCases, id: \.self) { domain in
                        if domain != MolibooDoorDomain.allCases.first { SettingsDivider() }
                        // completeStates guarantees every domain; a gap
                        // here would render nothing, never a guessed row.
                        if let state = states[domain] {
                            row(domain, state: state)
                        }
                    }
                    if saveFailed {
                        SettingsDivider()
                        Text("That change was not saved. The doors above are the last ones the server confirmed.")
                            .font(.caption).foregroundStyle(.secondary)
                            .frame(minHeight: 52)
                    }
                case .unavailable:
                    message(
                        "Doors are not available on this server yet. Until they are, goals, care and personal memory stay closed to your Moliboo.")
                case .failed(let text):
                    message(text)
                case .loading:
                    HStack { ProgressView(); Text("Loading doors…").font(.subheadline).foregroundStyle(.secondary) }
                        .frame(minHeight: 52)
                }
            }
        }
        .task { await load() }
    }

    private func message(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(text)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                HapticEngine.shared.play(.selection)
                Task { await load() }
            } label: {
                Label("Retry", systemImage: "arrow.clockwise")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Color.primary.opacity(0.08), in: Capsule())
            }
            .buttonStyle(.plain)
            .frame(minHeight: 44)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 6)
    }

    private func row(_ domain: MolibooDoorDomain, state: MolibooDoorState) -> some View {
        HStack(spacing: 12) {
            SettingsIconTile(symbol: state == .never ? "door.left.hand.closed" : "door.left.hand.open")
            VStack(alignment: .leading, spacing: 1) {
                Text(domain.title).font(.body.weight(.medium)).foregroundStyle(.primary)
                Text(domain.detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Menu {
                ForEach(MolibooDoorState.allCases, id: \.self) { choice in
                    Button(choice.title) { Task { await save(domain, choice) } }
                }
            } label: {
                Text(saving == domain ? "Saving…" : state.title)
                    .font(.subheadline.weight(.semibold))
            }
            .disabled(saving != nil)
            .accessibilityIdentifier("moliboo.doors.\(domain.rawValue)")
        }
        .frame(minHeight: 52)
    }

    private func load() async {
        phase = .loading
        saveFailed = false
        // One account for the whole flow: captured before the
        // request, passed to the API, re-checked on success and in
        // the catch. No binding, no doors -- and no cache read on
        // behalf of an account that is not signed in.
        guard let binding = await app.client.currentAccountBinding() else {
            phase = .failed(MolibooDoorsFailureCopy.accountChanged)
            return
        }
        do {
            let states = try await MolibooDoorsAPI(client: app.client)
                .doors(expectedBinding: binding)
            guard await app.client.isCurrent(binding) else {
                phase = .failed(MolibooDoorsFailureCopy.accountChanged)
                return
            }
            phase = .loaded(states)
        } catch {
            await applyFailure(error, binding: binding, displayed: nil)
        }
    }

    private func save(_ domain: MolibooDoorDomain, _ state: MolibooDoorState) async {
        saving = domain
        saveFailed = false
        defer { saving = nil }
        guard let binding = await app.client.currentAccountBinding() else {
            // These rows belonged to an account that is gone.
            phase = .failed(MolibooDoorsFailureCopy.accountChanged)
            return
        }
        guard case .loaded(let displayed) = phase else { return }
        do {
            // The rows become exactly what the server answered with,
            // and only while the account that asked is still here.
            let states = try await MolibooDoorsAPI(client: app.client)
                .set(domain, to: state, expectedBinding: binding)
            guard await app.client.isCurrent(binding) else {
                phase = .failed(MolibooDoorsFailureCopy.accountChanged)
                return
            }
            phase = .loaded(states)
        } catch {
            await applyFailure(error, binding: binding, displayed: displayed)
        }
    }

    /// The one catch path, route-not-found included: the binding is
    /// re-checked first, the cache is read only under a current
    /// binding, and displayed rows survive only on exact equality
    /// with the fresh complete cache (`MolibooDoorsSettingsFailurePolicy`).
    private func applyFailure(
        _ error: Error,
        binding: GreenfieldClient.AccountBinding,
        displayed: [MolibooDoorDomain: MolibooDoorState]?
    ) async {
        let outcome = MolibooDoorsSettingsFailurePolicy.outcome(
            error: error,
            bindingIsCurrent: await app.client.isCurrent(binding),
            displayed: displayed,
            cached: { MolibooDoorsCache.states() })
        switch outcome {
        case .accountChanged:
            phase = .failed(MolibooDoorsFailureCopy.accountChanged)
        case .cancelled:
            break
        case .unavailable:
            phase = .unavailable
        case .retainDisplayedRows:
            if let displayed {
                phase = .loaded(displayed)
                saveFailed = true
            }
        case .failed(let hasFreshConfirmedDoors):
            phase = .failed(MolibooDoorsFailureCopy.failure(
                hasFreshConfirmedDoors: hasFreshConfirmedDoors))
        }
    }
}
