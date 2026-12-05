import Foundation

// Starter Packs API (P11, FEATURES.md §12 — contract in StarterPackModels).
// Reads are publicly readable like the home feed, so they go through
// client.json; create/follow/delete mutate per-account state and need a
// Greenfield session (authenticatedJSON).
protocol StarterPackRepository: Sendable {
    func myPacks() async throws -> [StarterPack]
    func pack(id: String) async throws -> StarterPack
    func create(draft: StarterPackDraft) async throws -> StarterPack
    func follow(id: String, pack: StarterPack) async throws -> StarterPackFollowResult
    func delete(id: String) async throws -> Bool
    /// People search for the create sheet's member picker. The server
    /// search returns mixed hits; only profile hits carry a person.
    func searchPeople(query: String) async throws -> [DiscoverPerson]
}

actor GreenfieldStarterPackRepository: StarterPackRepository {
    private let client: GreenfieldClient

    init(client: GreenfieldClient) {
        self.client = client
    }

    func myPacks() async throws -> [StarterPack] {
        let value = try await client.json("GET", path: "/v1/starter-packs")
        return StarterPackPayloadDecoder.packs(from: value)
    }

    func pack(id: String) async throws -> StarterPack {
        let value = try await client.json("GET", path: "/v1/starter-packs/\(Self.pathEscaped(id))")
        guard let pack = StarterPackPayloadDecoder.pack(from: value) else {
            throw APIError.invalidResponse
        }
        return pack
    }

    func create(draft: StarterPackDraft) async throws -> StarterPack {
        guard draft.validationError == nil else { throw APIError.invalidResponse }
        // Server #361 takes ONLY title, description, icon, members, feeds
        // — unknown fields are rejected and members is required. Members
        // are actor ids (StarterPackDraft.memberActorIDs); handles are
        // never sent.
        let body: JSONValue = .object([
            "title": .string(draft.trimmedTitle),
            "description": .string(draft.trimmedDescription),
            "members": .array(draft.memberActorIDs.map(JSONValue.string)),
            "feeds": .array(draft.feedIDs.map(JSONValue.string)),
        ])
        let value: JSONValue = try await client.authenticatedJSON(
            "POST",
            path: "/v1/starter-packs",
            body: body
        )
        guard let pack = StarterPackPayloadDecoder.pack(from: value) else {
            throw APIError.invalidResponse
        }
        return pack
    }

    func follow(id: String, pack: StarterPack) async throws -> StarterPackFollowResult {
        let value: JSONValue = try await client.authenticatedJSON(
            "POST",
            path: "/v1/starter-packs/\(Self.pathEscaped(id))/follow",
            body: .object([:])
        )
        // Parsed against the server's per-member/per-feed status arrays
        // (see StarterPackPayloadDecoder.followResult): pending and
        // skipped members are reported as such, never as followed.
        return StarterPackPayloadDecoder.followResult(from: value, pack: pack)
    }

    func delete(id: String) async throws -> Bool {
        let value: JSONValue = try await client.authenticatedJSON(
            "DELETE",
            path: "/v1/starter-packs/\(Self.pathEscaped(id))",
            body: nil
        )
        return value["deleted"]?.bool ?? true
    }

    func searchPeople(query: String) async throws -> [DiscoverPerson] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        guard let encoded = trimmed.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else { return [] }
        let value = try await client.json(
            "GET",
            path: "/v1/search?q=\(encoded)&entityType=profile&limit=10"
        )
        let page = DiscoverPayloadDecoder.searchPage(from: value)
        return page.results.compactMap(\.person)
    }

    nonisolated private static func pathEscaped(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? value
    }
}
