import Foundation
import Observation
import SwiftUI

/// X audit finds 401, 404 and 407, as original Modula systems.
///
/// 401: a topic rests for 24 hours. A topic is the hashtag itself, so the
/// reason is always exact and shown; rests touch For You and Explore only,
/// never chronological Following, a timeline you open, your custom feeds or
/// search. 407: one identity's reposts can be quieted without muting them --
/// reposts never enter a Modula feed, so the real effect (new repost
/// notifications stop; posts and quotes untouched) is the server's own copy,
/// shown verbatim. 404: one registry for everything pinnable, one pin order.
///
/// The server is the only store. Nothing here is cached into truth: a failed
/// load is an honest error, and until the server slice is deployed these
/// panels say they could not load rather than inventing rows.
struct TopicRest: Identifiable, Equatable, Sendable {
    var tag: String
    var restsUntil: Date?
    var reason: String
    var id: String { tag }

    var untilLabel: String {
        guard let restsUntil else { return "Resting" }
        return "Resting until " + restsUntil.formatted(date: .abbreviated, time: .shortened)
    }
}

struct AuthorQuietRule: Identifiable, Equatable, Sendable {
    var identityID: String
    var handle: String
    var displayName: String
    var effect: String
    var id: String { identityID }
}

struct RegistryItem: Identifiable, Equatable, Sendable {
    var key: String
    var kind: String
    var targetID: String
    var title: String
    var detail: String
    var pinned: Bool
    var stale: Bool
    var id: String { key }

    var symbol: String {
        switch kind {
        case "topic": "number"
        case "community": "person.3.fill"
        case "channel": "megaphone.fill"
        default: "rectangle.stack.fill"
        }
    }
    var kindLabel: String {
        switch kind {
        case "topic": "Topic"
        case "community": "Community"
        case "channel": "Channel"
        default: "Feed"
        }
    }
}

struct RegistrySection: Identifiable, Equatable, Sendable {
    var kind: String
    var title: String
    var items: [RegistryItem]
    var id: String { kind }
}

enum QuietRegistryDecoder {
    static func date(_ raw: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: raw) ?? ISO8601DateFormatter().date(from: raw)
    }

    static func rests(from value: JSONValue) -> [TopicRest] {
        (value["topicRests"]?.array ?? []).compactMap { row in
            guard let tag = row["tag"]?.string else { return nil }
            return TopicRest(
                tag: tag,
                restsUntil: row["restsUntil"]?.string.flatMap(date),
                reason: row["reason"]?.string ?? "Posts carrying #\(tag) are resting."
            )
        }
    }

    static func authorRules(from value: JSONValue) -> [AuthorQuietRule] {
        (value["authorRules"]?.array ?? []).compactMap { row in
            guard let identityID = row["identityId"]?.string, let handle = row["handle"]?.string else { return nil }
            return AuthorQuietRule(
                identityID: identityID, handle: handle,
                displayName: row["displayName"]?.string ?? handle,
                effect: row["effect"]?.string ?? ""
            )
        }
    }

    static func item(_ row: JSONValue) -> RegistryItem? {
        guard let key = row["key"]?.string, let kind = row["kind"]?.string,
              let targetID = row["targetId"]?.string, let title = row["title"]?.string else { return nil }
        return RegistryItem(
            key: key, kind: kind, targetID: targetID, title: title,
            detail: row["detail"]?.string ?? "",
            pinned: row["pinned"]?.bool ?? false, stale: row["stale"]?.bool ?? false
        )
    }

    static func registry(from value: JSONValue) -> (pinned: [RegistryItem], sections: [RegistrySection], note: String) {
        let pinned = (value["pinned"]?.array ?? []).compactMap(item)
        let sections = (value["sections"]?.array ?? []).compactMap { row -> RegistrySection? in
            guard let kind = row["kind"]?.string, let title = row["title"]?.string else { return nil }
            return RegistrySection(kind: kind, title: title, items: (row["items"]?.array ?? []).compactMap(item))
        }
        return (pinned, sections, value["note"]?.string ?? "")
    }

    /// Search is over what the server returned, by title, detail and kind.
    static func filtered(_ items: [RegistryItem], query: String) -> [RegistryItem] {
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !needle.isEmpty else { return items }
        return items.filter {
            $0.title.lowercased().contains(needle)
                || $0.detail.lowercased().contains(needle)
                || $0.kindLabel.lowercased().contains(needle)
        }
    }

    /// The pinned keys after moving one row, or nil when the move is not real.
    static func movedKeys(_ pinned: [RegistryItem], key: String, by offset: Int) -> [String]? {
        guard let index = pinned.firstIndex(where: { $0.key == key }) else { return nil }
        let target = index + offset
        guard pinned.indices.contains(target) else { return nil }
        var keys = pinned.map(\.key)
        keys.swapAt(index, target)
        return keys
    }
}

struct QuietRegistryRepository: Sendable {
    let client: GreenfieldClient

    private static func escaped(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? value
    }

    func quiet() async throws -> (rests: [TopicRest], rules: [AuthorQuietRule]) {
        let value: JSONValue = try await client.authenticatedJSON("GET", path: "/v1/me/quiet")
        return (QuietRegistryDecoder.rests(from: value), QuietRegistryDecoder.authorRules(from: value))
    }

    func rest(tag: String) async throws {
        let clean = tag.hasPrefix("#") ? String(tag.dropFirst()) : tag
        let _: JSONValue = try await client.authenticatedJSON(
            "POST", path: "/v1/me/quiet/topics/\(Self.escaped(clean))/rest", body: .object([:]))
    }

    func restAll(tags: [String]) async throws {
        let clean = tags.map { $0.hasPrefix("#") ? String($0.dropFirst()) : $0 }
        let _: JSONValue = try await client.authenticatedJSON(
            "POST", path: "/v1/me/quiet/topics/rest-all",
            body: .object(["tags": .array(clean.map { .string($0) })]))
    }

    func wake(tag: String) async throws {
        let _: JSONValue = try await client.authenticatedJSON(
            "DELETE", path: "/v1/me/quiet/topics/\(Self.escaped(tag))/rest", body: nil)
    }

    func quietReposts(identityID: String) async throws {
        let _: JSONValue = try await client.authenticatedJSON(
            "POST", path: "/v1/me/quiet/identities/\(Self.escaped(identityID))/reposts", body: .object([:]))
    }

    func unquietReposts(identityID: String) async throws {
        let _: JSONValue = try await client.authenticatedJSON(
            "DELETE", path: "/v1/me/quiet/identities/\(Self.escaped(identityID))/reposts", body: nil)
    }

    func registry() async throws -> (pinned: [RegistryItem], sections: [RegistrySection], note: String) {
        let value: JSONValue = try await client.authenticatedJSON("GET", path: "/v1/me/pin-registry")
        return QuietRegistryDecoder.registry(from: value)
    }

    func setPinned(_ item: RegistryItem, pinned: Bool) async throws {
        let path = "/v1/me/pin-registry/\(item.kind)/\(Self.escaped(item.targetID))"
        let _: JSONValue = try await client.authenticatedJSON(
            pinned ? "POST" : "DELETE", path: path, body: pinned ? .object([:]) : nil)
    }

    func reorder(keys: [String]) async throws -> (pinned: [RegistryItem], sections: [RegistrySection], note: String) {
        let value: JSONValue = try await client.authenticatedJSON(
            "PUT", path: "/v1/me/pin-registry/order",
            body: .object(["keys": .array(keys.map { .string($0) })]))
        return QuietRegistryDecoder.registry(from: value)
    }
}

@MainActor
@Observable
final class QuietRegistryStore {
    private let repository: QuietRegistryRepository
    private(set) var rests: [TopicRest] = []
    private(set) var rules: [AuthorQuietRule] = []
    private(set) var pinned: [RegistryItem] = []
    private(set) var sections: [RegistrySection] = []
    private(set) var note = ""
    private(set) var loading = false
    private(set) var error: String?
    private(set) var busyKey: String?

    init(client: GreenfieldClient) { repository = QuietRegistryRepository(client: client) }

    func loadQuiet() async {
        loading = true; defer { loading = false }
        do {
            let loaded = try await repository.quiet()
            rests = loaded.rests; rules = loaded.rules; error = nil
        } catch { self.error = "Your quiet list could not load. Nothing was changed." }
    }

    func loadRegistry() async {
        loading = true; defer { loading = false }
        do { apply(try await repository.registry()); error = nil }
        catch { self.error = "Your pins could not load. Nothing was changed." }
    }

    private func apply(_ loaded: (pinned: [RegistryItem], sections: [RegistrySection], note: String)) {
        pinned = loaded.pinned; sections = loaded.sections; note = loaded.note
    }

    func wake(_ rest: TopicRest) async {
        busyKey = rest.tag; defer { busyKey = nil }
        do { try await repository.wake(tag: rest.tag); await loadQuiet() }
        catch { self.error = "That topic could not be woken. Try again." }
    }

    func remove(_ rule: AuthorQuietRule) async {
        busyKey = rule.identityID; defer { busyKey = nil }
        do { try await repository.unquietReposts(identityID: rule.identityID); await loadQuiet() }
        catch { self.error = "That rule could not be removed. Try again." }
    }

    func togglePin(_ item: RegistryItem) async {
        busyKey = item.key; defer { busyKey = nil }
        do {
            try await repository.setPinned(item, pinned: !item.pinned)
            await loadRegistry()
        } catch { self.error = "That pin could not be saved. Try again." }
    }

    func move(_ item: RegistryItem, by offset: Int) async {
        guard let keys = QuietRegistryDecoder.movedKeys(pinned, key: item.key, by: offset) else { return }
        busyKey = item.key; defer { busyKey = nil }
        do { apply(try await repository.reorder(keys: keys)); error = nil }
        catch { self.error = "That order could not be saved. Reload and try again." }
    }
}

/// One reviewable Quiet list: every rest and reposts-only rule, its reason,
/// and the way back.
struct QuietListSheet: View {
    @Environment(AppEnvironment.self) private var app
    @State private var store: QuietRegistryStore?

    var body: some View {
        ModulaGlassSheetScaffold(
            title: "Quiet list",
            subtitle: "Topics resting for 24 hours, and identities whose reposts are quiet. Following stays chronological and untouched.",
            identifier: "quiet.list"
        ) {
            if let store {
                if let error = store.error {
                    Text(error).font(.caption).foregroundStyle(.secondary)
                        .accessibilityIdentifier("quiet.error")
                }
                if store.loading, store.rests.isEmpty, store.rules.isEmpty {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 24)
                } else if store.rests.isEmpty, store.rules.isEmpty, store.error == nil {
                    ModulaEmptyState(
                        title: "Nothing is quiet.",
                        message: "Rest a topic from a post, or quiet one identity's reposts, and it will be reviewable here.",
                        symbol: "moon.zzz")
                }
                if !store.rests.isEmpty {
                    ModulaGlassSheetSection(
                        title: "Resting topics",
                        footer: "For You and Explore only. A timeline you open, your custom feeds and search always answer."
                    ) {
                        ForEach(Array(store.rests.enumerated()), id: \.element.id) { index, rest in
                            if index > 0 { ModulaGlassRowDivider() }
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("#\(rest.tag)").font(.body.weight(.semibold))
                                    Text(rest.untilLabel).font(.caption).foregroundStyle(.secondary)
                                    Text(rest.reason).font(.caption).foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer(minLength: 8)
                                Button("Wake") { Task { await store.wake(rest) } }
                                    .frame(minHeight: 44)
                                    .disabled(store.busyKey == rest.tag)
                                    .accessibilityIdentifier("quiet.wake.\(rest.tag)")
                            }
                            .padding(.horizontal, ModulaSpacing.md)
                            .padding(.vertical, ModulaSpacing.sm)
                        }
                    }
                }
                if !store.rules.isEmpty {
                    ModulaGlassSheetSection(title: "Reposts quiet") {
                        ForEach(Array(store.rules.enumerated()), id: \.element.id) { index, rule in
                            if index > 0 { ModulaGlassRowDivider() }
                            HStack(spacing: 12) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(rule.displayName).font(.body.weight(.semibold))
                                    Text("@\(rule.handle)").font(.caption).foregroundStyle(.secondary)
                                    Text(rule.effect).font(.caption).foregroundStyle(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer(minLength: 8)
                                Button("Remove") { Task { await store.remove(rule) } }
                                    .frame(minHeight: 44)
                                    .disabled(store.busyKey == rule.identityID)
                                    .accessibilityIdentifier("quiet.remove.\(rule.handle)")
                            }
                            .padding(.horizontal, ModulaSpacing.md)
                            .padding(.vertical, ModulaSpacing.sm)
                        }
                    }
                }
            }
        }
        .task {
            if store == nil { store = QuietRegistryStore(client: app.client) }
            await store?.loadQuiet()
        }
    }
}

/// Everything pinnable in one place: search, the pinned order, then feeds
/// and lists, topics, communities and channels.
struct PinRegistrySheet: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var store: QuietRegistryStore?
    @State private var query = ""

    var body: some View {
        ModulaGlassSheetScaffold(
            title: "Everything pinnable",
            subtitle: "One registry, one pin order.",
            identifier: "pins.registry"
        ) {
            if let store {
                TextField("Search feeds, topics, communities and channels", text: $query)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(12)
                    .modulaGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: true)
                    .accessibilityIdentifier("pins.search")
                if let error = store.error {
                    Text(error).font(.caption).foregroundStyle(.secondary)
                        .accessibilityIdentifier("pins.error")
                }
                if store.loading, store.sections.isEmpty {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 24)
                }
                let pinned = QuietRegistryDecoder.filtered(store.pinned, query: query)
                if !pinned.isEmpty {
                    ModulaGlassSheetSection(title: "Pinned", footer: store.note.isEmpty ? nil : store.note) {
                        ForEach(Array(pinned.enumerated()), id: \.element.id) { index, item in
                            if index > 0 { ModulaGlassRowDivider() }
                            row(item, store: store, reorder: query.isEmpty)
                        }
                    }
                }
                ForEach(store.sections) { section in
                    let items = QuietRegistryDecoder.filtered(section.items, query: query)
                    if !items.isEmpty {
                        ModulaGlassSheetSection(title: section.title) {
                            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                                if index > 0 { ModulaGlassRowDivider() }
                                row(item, store: store, reorder: false)
                            }
                        }
                    }
                }
            }
        }
        .task {
            if store == nil { store = QuietRegistryStore(client: app.client) }
            await store?.loadRegistry()
        }
    }

    @ViewBuilder
    private func row(_ item: RegistryItem, store: QuietRegistryStore, reorder: Bool) -> some View {
        HStack(spacing: 12) {
            Button { open(item) } label: {
                HStack(spacing: 12) {
                    Image(systemName: item.stale ? "pin.slash" : item.symbol)
                        .foregroundStyle(app.appearance.liveAccent)
                        .frame(width: 36, height: 36)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(item.title).font(.body.weight(.semibold)).lineLimit(1)
                        Text(item.stale ? item.detail : "\(item.kindLabel)\(item.detail.isEmpty ? "" : " · \(item.detail)")")
                            .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .buttonStyle(.plain)
            .disabled(item.stale || route(for: item) == nil)
            .accessibilityLabel("\(item.title), \(item.kindLabel)\(item.stale ? ", no longer available" : "")")
            if reorder {
                Button { Task { await store.move(item, by: -1) } } label: {
                    Image(systemName: "chevron.up").frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain).disabled(store.busyKey == item.key)
                .accessibilityLabel("Move \(item.title) up")
                Button { Task { await store.move(item, by: 1) } } label: {
                    Image(systemName: "chevron.down").frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain).disabled(store.busyKey == item.key)
                .accessibilityLabel("Move \(item.title) down")
            }
            Button { Task { await store.togglePin(item) } } label: {
                Image(systemName: item.pinned ? "pin.fill" : "pin")
                    .foregroundStyle(item.pinned ? app.appearance.liveAccent : .secondary)
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(store.busyKey == item.key)
            .accessibilityLabel(item.pinned ? "Unpin \(item.title)" : "Pin \(item.title)")
            .accessibilityIdentifier("pins.toggle.\(item.key)")
        }
        .padding(.horizontal, ModulaSpacing.md)
        .padding(.vertical, ModulaSpacing.sm)
    }

    /// Only destinations with an exact route open. A community has no
    /// by-id route today, so its row manages the pin and claims no more.
    private func route(for item: RegistryItem) -> AppRoute? {
        switch item.kind {
        case "feed": .home(item.targetID)
        case "topic": .topicFeed(item.targetID)
        case "channel": .channel(.channel(item.targetID))
        default: nil
        }
    }

    private func open(_ item: RegistryItem) {
        guard let route = route(for: item) else { return }
        dismiss()
        app.navigation.open(route)
        HapticEngine.shared.play(.navigation)
    }
}
