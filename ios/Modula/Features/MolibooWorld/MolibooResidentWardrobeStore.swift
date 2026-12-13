import Foundation
import Observation

// Resident wardrobe, device-local and account-keyed (wearables V2A).
// Item IDs and a scene only: no ownership, coins, entitlement, DNA or
// certificate field, so nothing here can claim inventory or cross-device
// truth. Sanitised on every read against the live fit table. Persistence
// happens inside mutations only — no didSet save, so a reset store can
// never resurrect a key after the account purge. One identity per phone:
// the purge deletes every account's look, and the UI says so plainly.

@MainActor @Observable
final class MolibooResidentWardrobeStore {
    static let shared = MolibooResidentWardrobeStore()
    static let keyPrefix = "moliboo.resident.wearables.v1."

    private let defaults: UserDefaults
    private(set) var accountID: String?
    private var record: Record?

    private struct Record: Codable {
        var registryID: String
        var items: [String: String] = [:]
        var sceneID: String?
    }

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func activate(accountID: String) {
        guard !accountID.isEmpty, self.accountID != accountID else { return }
        self.accountID = accountID
        record = defaults.data(forKey: Self.keyPrefix + accountID)
            .flatMap { try? JSONDecoder().decode(Record.self, from: $0) }
    }

    func resetForAccountChange() {
        accountID = nil
        record = nil
    }

    private func held(_ registryID: String) -> Record? {
        record.flatMap { $0.registryID == registryID ? $0 : nil }
    }

    func outfit(registryID: String, family: String, spriteFamily: String? = nil) -> ResidentOutfit {
        guard let held = held(registryID) else { return .bare }
        var items: [ResidentWearableSlot: String] = [:]
        for (slot, id) in held.items {
            if let slot = ResidentWearableSlot(rawValue: slot) { items[slot] = id }
        }
        return MolibooResidentWardrobeOffering.sanitised(
            ResidentOutfit(items: items), rigFamily: family, spriteFamily: spriteFamily)
    }

    /// Raw values are the shipped ones for Studio, Meadow and Library,
    /// so a home chosen before the new scenes is the same home after.
    func scene(registryID: String) -> MolibooHomeScene {
        guard let raw = held(registryID)?.sceneID,
              let scene = MolibooHomeScene(rawValue: raw) else { return .studio }
        return scene
    }

    func toggle(item: ResidentWearableItem, registryID: String, family: String) {
        guard accountID != nil, item.fits.contains(family) else { return }
        var next = held(registryID) ?? Record(registryID: registryID)
        if next.items[item.slot.rawValue] == item.id {
            next.items[item.slot.rawValue] = nil
        } else {
            next.items[item.slot.rawValue] = item.id
        }
        record = next
        persist()
    }

    /// Toggle one offered piece, whichever renderer draws it. The
    /// piece must be in the catalogue this body is really offered, so
    /// a stale card can never save boots onto a wisp.
    func toggle(piece: MolibooWardrobePiece, registryID: String, family: String,
                spriteFamily: String? = nil) {
        guard accountID != nil,
              MolibooResidentWardrobeOffering.pieces(rigFamily: family, spriteFamily: spriteFamily)
                .contains(piece) else { return }
        var next = held(registryID) ?? Record(registryID: registryID)
        if next.items[piece.slot.rawValue] == piece.id {
            next.items[piece.slot.rawValue] = nil
        } else {
            next.items[piece.slot.rawValue] = piece.id
        }
        record = next
        persist()
    }

    /// Wear a whole look at once. Sanitised here again, so a stale or
    /// lying preset can never put boots on a wisp.
    func apply(outfit: ResidentOutfit, registryID: String, family: String,
               spriteFamily: String? = nil) {
        guard accountID != nil else { return }
        var next = held(registryID) ?? Record(registryID: registryID)
        next.items = Dictionary(uniqueKeysWithValues:
            MolibooResidentWardrobeOffering.sanitised(outfit, rigFamily: family, spriteFamily: spriteFamily)
                .items.map { ($0.key.rawValue, $0.value) })
        record = next
        persist()
    }

    func clearItems(registryID: String) {
        guard accountID != nil, var next = held(registryID) else { return }
        next.items = [:]
        record = next
        persist()
    }

    func setScene(_ scene: MolibooHomeScene, registryID: String) {
        guard accountID != nil else { return }
        var next = held(registryID) ?? Record(registryID: registryID)
        next.sceneID = scene.rawValue
        record = next
        persist()
    }

    private func persist() {
        guard let accountID, let record,
              let data = try? JSONEncoder().encode(record) else { return }
        defaults.set(data, forKey: Self.keyPrefix + accountID)
    }
}
