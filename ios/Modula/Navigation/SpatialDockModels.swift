import SwiftUI

// MARK: - Dock models (kept from the deleted SpatialModulesDock.swift)
//
// The `SpatialModulesDock` view itself was deleted in the shared-sheet build
// (step 2): the live dock is `SpatialDockLayer` + `InstalledModulesPanel`.
// These three models stay: pins are the dock's persisted favourites, and the
// sort + tile types are exercised by `SpatialNavigationTests`. The live panel
// reads pins/order through `ModulesDockPrefs`; nothing else in the app
// references these types.

/// On-device favourites + their order. No server route exists for dock pins.
enum SpatialDockPins {
    static let key = "spatial.dock.pinned"

    static func load(defaults: UserDefaults = .standard) -> [String] {
        defaults.stringArray(forKey: key) ?? []
    }

    static func isPinned(_ id: String, defaults: UserDefaults = .standard) -> Bool {
        load(defaults: defaults).contains(id)
    }

    static func toggle(_ id: String, defaults: UserDefaults = .standard) {
        var list = load(defaults: defaults)
        if let index = list.firstIndex(of: id) { list.remove(at: index) } else { list.append(id) }
        defaults.set(list, forKey: key)
    }

    /// Long-press arrange: move a pinned module one place earlier (-1) or later (+1).
    static func move(_ id: String, by step: Int, defaults: UserDefaults = .standard) {
        var list = load(defaults: defaults)
        guard let index = list.firstIndex(of: id) else { return }
        let target = min(max(index + step, 0), list.count - 1)
        guard target != index else { return }
        list.remove(at: index)
        list.insert(id, at: target)
        defaults.set(list, forKey: key)
    }
}

/// One launcher tile, resolved from the registry.
struct SpatialDockModule: Identifiable, Hashable {
    let product: CatalogueProduct
    let runnable: Bool
    var id: String { product.moduleId }
    var entryPoint: AppRoute { .module(product.moduleId, localPath: nil) }
}

enum SpatialDockSort: String, CaseIterable, Identifiable {
    case recent, name, publisher
    var id: String { rawValue }
    var title: String {
        switch self {
        case .recent: "Recently used"
        case .name: "Name"
        case .publisher: "Publisher"
        }
    }

    func sorted(_ modules: [SpatialDockModule], recents: [String]) -> [SpatialDockModule] {
        switch self {
        case .name:
            return modules.sorted { $0.product.name.localizedCaseInsensitiveCompare($1.product.name) == .orderedAscending }
        case .publisher:
            return modules.sorted {
                let order = $0.product.publisherName.localizedCaseInsensitiveCompare($1.product.publisherName)
                if order == .orderedSame { return $0.product.name.localizedCaseInsensitiveCompare($1.product.name) == .orderedAscending }
                return order == .orderedAscending
            }
        case .recent:
            let rank = Dictionary(recents.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
            return modules.sorted {
                let a = rank[$0.id] ?? Int.max, b = rank[$1.id] ?? Int.max
                if a != b { return a < b }
                return $0.product.name.localizedCaseInsensitiveCompare($1.product.name) == .orderedAscending
            }
        }
    }
}
