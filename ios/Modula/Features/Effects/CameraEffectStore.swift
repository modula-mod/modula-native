import Foundation
import Observation
import UIKit

// MARK: - P9 Stage 1: the effect browser store
//
// Owns the effect list (built-ins always, Forge effects when the
// registry answers), search, category filter, favourites and recents.
// The camera never waits on the network: built-ins load instantly and
// the server list merges in behind them. A failed server load leaves
// the built-ins in place and records the error for the browser to show
// — it never empties the browser.

enum CameraEffectsLoadState: Equatable {
    case idle
    case loading
    case loaded
    case failed(String)
}

@MainActor @Observable
final class CameraEffectStore {
    private let repository: any EffectsRepository
    private static let favouritesKey = "modula.cameraEffects.favourites.v1"
    private static let recentKey = "modula.cameraEffects.recent.v1"
    private static let maxRecent = 8

    private(set) var effects: [CameraEffect] = CameraEffect.builtInPack()
    private(set) var state: CameraEffectsLoadState = .idle
    /// True once the server effect registry has answered a list request.
    /// The registry is live; it is Forge-sourced effects that may still
    /// be absent, and the browser's copy must not confuse the two.
    private(set) var registryAvailable = false
    private(set) var lastError: String?
    private(set) var thumbnails: [String: UIImage] = [:]
    var searchText = ""
    var selectedCategory: CameraEffectCategory?

    private(set) var favourites: Set<String>

    private(set) var recentIDs: [String]

    init(repository: any EffectsRepository) {
        self.repository = repository
        self.favourites = Set(UserDefaults.standard.stringArray(forKey: Self.favouritesKey) ?? [])
        self.recentIDs = UserDefaults.standard.stringArray(forKey: Self.recentKey) ?? []
    }

    convenience init(client: GreenfieldClient) {
        self.init(repository: GreenfieldEffectsRepository(client: client))
    }

    // MARK: - Derived lists

    var favouriteEffects: [CameraEffect] {
        effects.filter { favourites.contains($0.id) && CameraDeviceCapabilities.canRun($0) }
    }

    var recentEffects: [CameraEffect] {
        recentIDs.compactMap { id in effects.first { $0.id == id } }.filter { CameraDeviceCapabilities.canRun($0) }
    }

    var forgeEffects: [CameraEffect] {
        effects.filter { $0.isForge && CameraDeviceCapabilities.canRun($0) }
    }

    var visibleEffects: [CameraEffect] {
        // Capability gating (Stage 2): an effect this device cannot
        // run is not shown at all — no face tracking, no face effects;
        // no world tracking, no world effects.
        var list = effects.filter { CameraDeviceCapabilities.canRun($0) }
        if let category = selectedCategory {
            list = list.filter { $0.category == category }
        }
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if !query.isEmpty {
            list = list.filter {
                $0.title.lowercased().contains(query)
                    || ($0.author?.lowercased().contains(query) ?? false)
                    || $0.category.title.lowercased().contains(query)
            }
        }
        return list
    }

    var hasServerEffects: Bool { !forgeEffects.isEmpty }

    func isFavourite(_ effect: CameraEffect) -> Bool {
        favourites.contains(effect.id)
    }

    func thumbnail(for effect: CameraEffect) -> UIImage? {
        thumbnails[effect.id]
    }

    // MARK: - Loading

    func loadIfNeeded() async {
        if state == .loading || state == .loaded { return }
        await refresh()
    }

    func refresh() async {
        state = effects.isEmpty ? .loading : .loaded
        lastError = nil
        do {
            let page = try await repository.listEffects(cursor: nil)
            registryAvailable = true
            merge(serverEffects: page.items)
            state = .loaded
            // Signed-in users get their server favourites merged in, so
            // a favourite survives across devices. Signed-out (401) or
            // a registry that is not there yet just keeps the local set.
            if let ids = try? await repository.listFavouriteIDs() {
                let known = Set(effects.map(\.id))
                favourites.formUnion(ids.filter { known.contains($0) })
                persistFavourites()
            }
        } catch {
            if GreenfieldEffectsRepository.isRegistryUnavailable(error) {
                registryAvailable = false
                // The registry is not deployed yet — built-ins are the
                // whole browser, and that is not an error state.
                state = .loaded
            } else {
                state = .failed((error as? APIError)?.userFacingMessage ?? "Could not load effects.")
                lastError = (error as? APIError)?.userFacingMessage ?? "Could not load effects."
            }
        }
    }

    /// Server effects win on id collision (a Forge effect may shadow a
    /// built-in look of the same id) and on title: a built-in stand-in
    /// for a seeded server effect (Golden Hour, Midnight) steps aside
    /// once the server list arrives instead of showing twice. Server
    /// effects lead in the order the server returned them (featured
    /// first), then the built-ins in pack order.
    private func merge(serverEffects: [CameraEffect]) {
        var byID: [String: CameraEffect] = [:]
        for effect in effects { byID[effect.id] = effect }
        for effect in serverEffects { byID[effect.id] = effect }
        let serverTitles = Set(serverEffects.map { $0.title.lowercased() })
        var serverOrder: [String: Int] = [:]
        for (offset, effect) in serverEffects.enumerated() {
            serverOrder[effect.id] = offset
        }
        let builtInOrder = CameraEffect.builtInPack().map(\.id)
        effects = byID.values
            .filter { effect in
                // Keep what the repository actually returned, by id:
                // serverID is nil for the local repository's built-ins,
                // and keying on it erased the whole browser. A built-in
                // stand-in still steps aside: different id, same title.
                serverOrder[effect.id] != nil || !serverTitles.contains(effect.title.lowercased())
            }
            .sorted { a, b in
                let aServer = serverOrder[a.id] ?? Int.max
                let bServer = serverOrder[b.id] ?? Int.max
                if aServer != bServer { return aServer < bServer }
                let aBuiltIn = builtInOrder.firstIndex(of: a.id) ?? Int.max
                let bBuiltIn = builtInOrder.firstIndex(of: b.id) ?? Int.max
                if aBuiltIn != bBuiltIn { return aBuiltIn < bBuiltIn }
                return a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending
            }
    }

    func loadThumbnailsIfNeeded() async {
        let missing = effects.filter { thumbnails[$0.id] == nil }
        guard !missing.isEmpty else { return }
        let sample = CameraEffectPipeline.sampleImage()
        let rendered = await CameraEffectPipeline.thumbnails(for: missing, sample: sample)
        for (id, image) in rendered { thumbnails[id] = image }
    }

    // MARK: - Favourites and recents

    func toggleFavourite(_ effect: CameraEffect) {
        if favourites.contains(effect.id) {
            favourites.remove(effect.id)
        } else {
            favourites.insert(effect.id)
        }
        persistFavourites()
        // Server favourite is best effort: a signed-out user still gets
        // the local favourite, and a failed call never flips the UI back.
        if effect.isServerEffect, let serverID = effect.serverID {
            Task {
                try? await repository.setFavourite(id: serverID, favourite: favourites.contains(effect.id))
            }
        }
    }

    func recordUse(_ effect: CameraEffect) {
        recentIDs.removeAll { $0 == effect.id }
        recentIDs.insert(effect.id, at: 0)
        if recentIDs.count > Self.maxRecent {
            recentIDs = Array(recentIDs.prefix(Self.maxRecent))
        }
        persistRecent()
        if effect.isServerEffect, let serverID = effect.serverID {
            Task { await repository.recordUse(id: serverID) }
        }
    }

    // MARK: - Persistence (local only; favourites are per device)

    private func persistFavourites() {
        UserDefaults.standard.set(Array(favourites), forKey: Self.favouritesKey)
    }

    private func persistRecent() {
        UserDefaults.standard.set(recentIDs, forKey: Self.recentKey)
    }

    /// Account change: favourites and recents are the previous account's
    /// saved selections, not device-level content. Store instances are
    /// view-owned (StoryCamera's `@State`), so AppEnvironment cannot reach
    /// a live instance — this static entry point removes the persisted
    /// copies, which is what a future instance would load.
    static func removeSavedSelectionsForAccountChange(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: favouritesKey)
        defaults.removeObject(forKey: recentKey)
    }

    /// In-memory companion to `removeSavedSelectionsForAccountChange()` for
    /// any live instance: drops the loaded selections so a later toggle
    /// cannot re-save the previous account's set.
    func resetForAccountChange() {
        favourites = []
        recentIDs = []
        Self.removeSavedSelectionsForAccountChange()
    }
}
