import Foundation
import SwiftUI

// MARK: - Doors (server migration 187, Matei's ideas Moliboo 1)
//
// What your Moliboo may bring up, per structured source that exists:
// goals, care and personal memory. The server is the authority and
// audits every evaluation content-free; this file asks it, caches the
// last known states for the synchronous on-device retrieval path, and
// renders the settings rows. A closed door hides a subject from the
// companion, never from its owner: the memory centre, sync and export
// do not consult doors. There are no topic doors -- nothing tags a
// memory with a topic, and guessing from words would leak.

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

/// Last known door states, for the synchronous retrieval path and for a
/// greeting whose evaluation cannot reach the server. Absent cache is
/// the pre-Doors status quo (open); a state the person set is never
/// forgotten by a failed request. Purged on account change with the
/// memory it governs.
enum MolibooDoorsCache {
    private static let key = "moliboo.doors.states.v1"

    static func states() -> [MolibooDoorDomain: MolibooDoorState] {
        let raw = UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]
        return Dictionary(uniqueKeysWithValues: raw.compactMap { domain, state in
            guard let d = MolibooDoorDomain(rawValue: domain),
                  let s = MolibooDoorState(rawValue: state) else { return nil }
            return (d, s)
        })
    }

    static func store(_ states: [MolibooDoorDomain: MolibooDoorState]) {
        var merged = self.states()
        for (domain, state) in states { merged[domain] = state }
        UserDefaults.standard.set(
            Dictionary(uniqueKeysWithValues: merged.map { ($0.key.rawValue, $0.value.rawValue) }),
            forKey: key)
    }

    static func state(_ domain: MolibooDoorDomain) -> MolibooDoorState {
        states()[domain] ?? .open
    }

    /// Retrieval access from cache, mirroring the server rule: open is
    /// free, ask-first is prompted-only (what the person asked about,
    /// no pinned injection), never is denied.
    static func retrievalAccess(_ domain: MolibooDoorDomain) -> MolibooDoorAccess {
        switch state(domain) {
        case .open: .allowed
        case .askFirst: .promptedOnly
        case .never: .denied
        }
    }

    static func purgeForAccountChange() {
        UserDefaults.standard.removeObject(forKey: key)
    }
}

struct MolibooDoorsAPI: Sendable {
    let client: GreenfieldClient

    func doors() async throws -> [MolibooDoorDomain: MolibooDoorState] {
        let value = try await client.authenticatedJSON("GET", path: "/v1/me/moliboo/doors")
        let states = Self.parse(value["doors"]?.array ?? [])
        MolibooDoorsCache.store(states)
        return states
    }

    func set(_ domain: MolibooDoorDomain, to state: MolibooDoorState) async throws {
        let value = try await client.authenticatedJSON(
            "PUT", path: "/v1/me/moliboo/doors/\(domain.rawValue)",
            body: .object(["state": .string(state.rawValue)]))
        MolibooDoorsCache.store(Self.parse(value["doors"]?.array ?? []))
    }

    /// The audited policy ask. On failure the caller falls back to the
    /// cache, so a set door still holds offline and an unset one keeps
    /// the status quo.
    func evaluate(purpose: String, domains: [MolibooDoorDomain]) async throws -> [MolibooDoorDomain: MolibooDoorAccess] {
        let value = try await client.authenticatedJSON(
            "POST", path: "/v1/me/moliboo/doors/evaluate",
            body: .object([
                "purpose": .string(purpose),
                "domains": .array(domains.map { .string($0.rawValue) }),
            ]))
        var access: [MolibooDoorDomain: MolibooDoorAccess] = [:]
        var states: [MolibooDoorDomain: MolibooDoorState] = [:]
        for row in value["decisions"]?.array ?? [] {
            guard let domain = row["domain"]?.string.flatMap(MolibooDoorDomain.init(rawValue:))
            else { continue }
            if let a = row["access"]?.string.flatMap(MolibooDoorAccess.init(rawValue:)) {
                access[domain] = a
            }
            if let s = row["state"]?.string.flatMap(MolibooDoorState.init(rawValue:)) {
                states[domain] = s
            }
        }
        MolibooDoorsCache.store(states)
        return access
    }

    private static func parse(_ rows: [JSONValue]) -> [MolibooDoorDomain: MolibooDoorState] {
        Dictionary(uniqueKeysWithValues: rows.compactMap { row in
            guard let d = row["domain"]?.string.flatMap(MolibooDoorDomain.init(rawValue:)),
                  let s = row["state"]?.string.flatMap(MolibooDoorState.init(rawValue:))
            else { return nil }
            return (d, s)
        })
    }
}

// MARK: - Settings rows

/// Doors in Settings -> Moliboo. Honest states: loading, the real server
/// rows, or a plain failure with retry -- never a local toggle that
/// pretends the server agreed.
struct MolibooDoorsSettingsSection: View {
    @Environment(AppEnvironment.self) private var app
    @State private var states: [MolibooDoorDomain: MolibooDoorState]?
    @State private var failed = false
    @State private var saving: MolibooDoorDomain?

    var body: some View {
        SettingsGroup(
            title: "Doors",
            subtitle: "What your Moliboo may bring up. Ask first means only when you raise it; never mention keeps it out of greetings and conversation. Your own memory centre and export always show everything."
        ) {
            SettingsToggleCard {
                if let states {
                    ForEach(Array(MolibooDoorDomain.allCases.enumerated()), id: \.element) { index, domain in
                        if index > 0 { SettingsDivider() }
                        row(domain, state: states[domain] ?? .open)
                    }
                } else if failed {
                    HStack {
                        Text("Doors could not be loaded.")
                            .font(.subheadline).foregroundStyle(.secondary)
                        Spacer()
                        Button("Retry") { Task { await load() } }
                            .font(.subheadline.weight(.semibold))
                    }
                    .frame(minHeight: 52)
                } else {
                    HStack { ProgressView(); Text("Loading doors…").font(.subheadline).foregroundStyle(.secondary) }
                        .frame(minHeight: 52)
                }
            }
        }
        .task { await load() }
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
        failed = false
        do { states = try await MolibooDoorsAPI(client: app.client).doors() }
        catch { failed = true }
    }

    private func save(_ domain: MolibooDoorDomain, _ state: MolibooDoorState) async {
        saving = domain
        defer { saving = nil }
        do {
            try await MolibooDoorsAPI(client: app.client).set(domain, to: state)
            states?[domain] = state
        } catch {
            // The server did not agree, so the row does not move.
            failed = states == nil
        }
    }
}
