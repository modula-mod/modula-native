import Foundation
import Observation

/// Thin client for the GreenField Moliboo game routes. Only real, server-backed routes;
/// every response is decoded from the server and nothing is invented locally.
struct MolibooGameAPI: Sendable {
    let client: GreenfieldClient
    let binding: GreenfieldClient.AccountBinding

    static func forAccount(_ accountID: String?, client: GreenfieldClient) async throws -> Self {
        guard let binding = try await client.accountBinding(expectedAccountID: accountID) else {
            throw APIError.unauthenticated
        }
        return Self(client: client, binding: binding)
    }

    private func request(_ method: String, path: String, body: JSONValue? = nil) async throws -> JSONValue {
        try Task.checkCancellation()
        return try await client.authenticatedJSON(method, path: path, body: body,
                                                  coalesceGET: false, expectedAccount: binding)
    }

    enum Path {
        static let items = "/v1/moliboo/catalogue/items"
        static let outfitSets = "/v1/moliboo/catalogue/outfits"
        static let inventory = "/v1/moliboo/inventory"
        static let savedOutfits = "/v1/moliboo/outfits"
        static let quests = "/v1/moliboo/quests"
        static let activities = "/v1/moliboo/activities/complete"
        static func state(_ c: String) -> String { "/v1/moliboo/characters/\(c)/state" }
        static func equip(_ c: String) -> String { "/v1/moliboo/characters/\(c)/equip" }
        static func care(_ c: String) -> String { "/v1/moliboo/characters/\(c)/care" }
        static func skill(_ c: String, _ s: String) -> String { "/v1/moliboo/characters/\(c)/skills/\(s)/use" }
        static func outfit(_ id: String) -> String { "/v1/moliboo/outfits/\(id)" }
        static func claim(_ q: String) -> String { "/v1/moliboo/quests/\(q)/claim" }
    }

    private struct SetsEnvelope: Decodable { let sets: [MolibooCuratedOutfit] }
    private struct SavedEnvelope: Decodable { let outfits: [MolibooSavedOutfit] }
    private struct SavedOne: Decodable { let outfit: MolibooSavedOutfit }
    private struct StateEnvelope: Decodable { let state: MolibooCharacterState }

    private func decode<T: Decodable>(_ value: JSONValue, as: T.Type = T.self) throws -> T {
        try JSONDecoder().decode(T.self, from: JSONEncoder().encode(value))
    }
    private func key() -> String { "ios-\(UUID().uuidString.lowercased())" }

    func inventory() async throws -> MolibooInventory {
        try decode(await request("GET", path: Path.inventory))
    }
    /// Server #477's read-only wardrobe catalogue. Authenticated so
    /// `owned` is the caller's own inventory; an undeployed route
    /// throws `APIError.routeNotFound` and the caller says so plainly
    /// instead of showing an invented shelf.
    func wardrobeCatalogue() async throws -> [MolibooWardrobeCatalogueItem] {
        let catalogue: MolibooWardrobeCatalogue = try decode(
            await request("GET", path: "/v1/moliboos/wardrobe/catalogue"))
        guard let items = catalogue.sanitisedItems else { throw APIError.invalidResponse }
        return items
    }
    func outfitSets() async throws -> [MolibooCuratedOutfit] {
        try decode(await request("GET", path: Path.outfitSets), as: SetsEnvelope.self).sets
    }
    func savedOutfits() async throws -> [MolibooSavedOutfit] {
        try decode(await request("GET", path: Path.savedOutfits), as: SavedEnvelope.self).outfits
    }
    func saveOutfit(name: String, characterId: String, itemIds: [String]) async throws -> MolibooSavedOutfit {
        let body: JSONValue = .object(["name": .string(name), "characterId": .string(characterId), "itemIds": .array(itemIds.map(JSONValue.string))])
        return try decode(await request("POST", path: Path.savedOutfits, body: body), as: SavedOne.self).outfit
    }
    func deleteOutfit(_ id: String) async throws {
        _ = try await request("DELETE", path: Path.outfit(id))
    }
    func state(_ characterId: String) async throws -> MolibooCharacterState {
        try decode(await request("GET", path: Path.state(characterId)))
    }
    func equip(_ characterId: String, setId: String? = nil, outfitId: String? = nil, itemIds: [String]? = nil) async throws -> MolibooCharacterState {
        var body: [String: JSONValue] = ["idempotencyKey": .string(key())]
        if let setId { body["setId"] = .string(setId) }
        if let outfitId { body["outfitId"] = .string(outfitId) }
        if let itemIds { body["itemIds"] = .array(itemIds.map(JSONValue.string)) }
        return try decode(await request("POST", path: Path.equip(characterId), body: .object(body)), as: StateEnvelope.self).state
    }
    func care(_ characterId: String, action: MolibooGameCareAction) async throws -> (counted: Bool, state: MolibooCharacterState) {
        struct R: Decodable { let counted: Bool; let state: MolibooCharacterState }
        let r: R = try decode(await request("POST", path: Path.care(characterId),
                                                            body: .object(["action": .string(action.rawValue), "idempotencyKey": .string(key())])))
        return (r.counted, r.state)
    }
    func useSkill(_ characterId: String, skillId: String) async throws -> MolibooCharacterState {
        try decode(await request("POST", path: Path.skill(characterId, skillId),
                                                  body: .object(["idempotencyKey": .string(key())])), as: StateEnvelope.self).state
    }
    func quests() async throws -> [MolibooQuest] {
        try decode(await request("GET", path: Path.quests), as: MolibooQuestBoard.self).quests
    }
    func claim(_ questId: String, characterId: String) async throws {
        _ = try await request("POST", path: Path.claim(questId), body: .object(["characterId": .string(characterId)]))
    }
    func completeActivity(_ activity: MolibooGameActivity, characterId: String) async throws {
        _ = try await request("POST", path: Path.activities, body: .object([
            "activityId": .string(activity.rawValue), "characterId": .string(characterId), "idempotencyKey": .string(key()),
        ]))
    }
}

/// Screen state for the game systems of one Moliboo. Server is the source of truth: after every
/// write the returned state replaces local state (no optimistic ownership).
@MainActor @Observable
final class MolibooGameStore {
    let characterId: String
    private let api: MolibooGameAPI

    var inventory: MolibooInventory?
    var sets: [MolibooCuratedOutfit] = []
    var saved: [MolibooSavedOutfit] = []
    var state: MolibooCharacterState?
    var quests: [MolibooQuest] = []
    private(set) var busy = false
    private(set) var loadProblem: String?
    var message: String?

    init(nativeCharacterID: String, api: MolibooGameAPI) {
        self.characterId = MolibooGameCharacterID.server(for: nativeCharacterID)
        self.api = api
    }

    func item(_ id: String) -> MolibooGameItem? { inventory?.entries.first { $0.item.itemId == id }?.item }

    func loadAll() async {
        await run(nil, loading: true) {
            async let inv = self.api.inventory()
            async let sets = self.api.outfitSets()
            async let saved = self.api.savedOutfits()
            async let state = self.api.state(self.characterId)
            async let quests = self.api.quests()
            let (i, s, sv, st, q) = try await (inv, sets, saved, state, quests)
            try Task.checkCancellation()
            guard st.characterId == self.characterId, st.outfitSet.characterId == self.characterId else {
                throw APIError.invalidResponse
            }
            self.inventory = i
            self.sets = s
            self.saved = sv
            self.state = st
            self.quests = q
            self.loadProblem = nil
        }
    }

    func equip(set: MolibooCuratedOutfit) async {
        await run("Wearing \(set.name)") {
            self.state = try await self.api.equip(self.characterId, setId: set.setId)
        } refresh: {
            self.quests = try await self.api.quests()
        }
    }
    func equip(saved outfit: MolibooSavedOutfit) async {
        await run("Wearing \(outfit.name)") {
            self.state = try await self.api.equip(self.characterId, outfitId: outfit.outfitId)
        } refresh: {
            self.quests = try await self.api.quests()
        }
    }
    func saveCurrent(named name: String) async {
        guard let ids = state?.equipped.itemIds, !ids.isEmpty else { message = "Put something on first"; return }
        await run("Saved “\(name)”") {
            _ = try await self.api.saveOutfit(name: name, characterId: self.characterId, itemIds: ids)
        } refresh: {
            self.saved = try await self.api.savedOutfits()
            self.quests = try await self.api.quests()
        }
    }
    func delete(_ outfit: MolibooSavedOutfit) async {
        await run(nil) {
            try await self.api.deleteOutfit(outfit.outfitId)
        } refresh: {
            self.saved = try await self.api.savedOutfits()
        }
    }
    func care(_ action: MolibooGameCareAction) async {
        await run(nil) {
            let r = try await self.api.care(self.characterId, action: action)
            self.state = r.state
            self.message = r.counted ? "\(action.title) ✓" : "Already happy. That one counts again in a bit"
        } refresh: {
            self.quests = try await self.api.quests()
        }
    }
    func useSkill() async {
        guard let skill = state?.skill else { return }
        await run(skill.name) {
            self.state = try await self.api.useSkill(self.characterId, skillId: skill.skillId)
        } refresh: {
            self.quests = try await self.api.quests()
        }
    }
    func claim(_ quest: MolibooQuest) async {
        await run("Reward collected") {
            try await self.api.claim(quest.questId, characterId: self.characterId)
        } refresh: {
            async let q = self.api.quests()
            async let i = self.api.inventory()
            async let s = self.api.state(self.characterId)
            async let sets = self.api.outfitSets()
            (self.quests, self.inventory, self.state, self.sets) = try await (q, i, s, sets)
        }
    }
    func finish(_ activity: MolibooGameActivity) async {
        await run("\(activity.title) done") {
            try await self.api.completeActivity(activity, characterId: self.characterId)
        } refresh: {
            self.quests = try await self.api.quests()
        }
    }

    /// One in-flight operation. Once a write succeeds, retry only the
    /// authoritative reads. A failed quest refresh must not replay a claim.
    private func run(
        _ success: String?, loading: Bool = false,
        _ work: @MainActor () async throws -> Void,
        refresh: (@MainActor () async throws -> Void)? = nil
    ) async {
        guard !busy, loading || loadProblem == nil else { return }
        busy = true
        message = nil
        defer { busy = false }
        do {
            try await work()
        } catch {
            guard !Task.isCancelled else { return }
            if loading {
                loadProblem = Self.loadFailure(error)
            } else {
                message = (error as? APIError)?.userFacingMessage ?? "Couldn’t confirm the change. Refresh before trying again."
            }
            return
        }
        if let refresh {
            do { try await refresh() }
            catch {
                loadProblem = "Change saved. Refresh to see the latest inventory and quests."
                return
            }
        }
        if let success { message = success }
    }

    static func loadFailure(_ error: Error) -> String {
        switch error {
        case APIError.routeNotFound:
            "This server doesn’t offer Moliboo game systems yet."
        case APIError.accountChanged, APIError.unauthenticated:
            "Sign in again to view your Moliboo."
        case is DecodingError, APIError.invalidResponse:
            "The server returned an unreadable Moliboo update."
        default:
            (error as? APIError)?.userFacingMessage ?? "Couldn’t refresh your Moliboo. Check your connection and try again."
        }
    }
}
