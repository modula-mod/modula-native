import Foundation
import Observation

/// P18 Mini Apps state: the Apps catalogue, the account's installs, and
/// the pinned package hash recorded at install time (the host compares it
/// against the launch grant before anything renders — design 6.1).
@MainActor @Observable
final class MiniAppStore {
    private let repository: any MiniAppRepository
    private(set) var catalogue: [MiniAppItem] = []
    private(set) var installs: [MiniAppItem] = []
    private(set) var isLoading = false
    private(set) var errorMessage: String?
    /// Package hash recorded when each app was installed, per app id.
    private(set) var installedHashes: [String: String] = [:]

    init(client: GreenfieldClient) {
        self.repository = GreenfieldMiniAppRepository(client: client)
    }

    var repositoryAccess: any MiniAppRepository { repository }

    func isInstalled(_ id: String) -> Bool {
        installs.contains { $0.id == id }
    }

    func load() async {
        isLoading = true
        errorMessage = nil
        do {
            catalogue = try await repository.catalogue(category: nil)
            installs = try await repository.myInstalls()
            for item in installs {
                if let hash = item.packageHash { installedHashes[item.id] = hash }
            }
        } catch {
            errorMessage = "We could not load the Apps catalogue. Please try again."
        }
        isLoading = false
    }

    func install(_ item: MiniAppItem) async {
        // Section 5.3: an app that needs a newer host or bridge than this
        // client provides is not installed in the first place.
        if let manifest = item.manifest, let refusal = manifest.hostCompatibilityRefusal {
            errorMessage = refusal
            return
        }
        do {
            let result = try await repository.install(id: item.id)
            if let hash = result.packageHash { installedHashes[item.id] = hash }
            installs = try await repository.myInstalls()
            catalogue = try await repository.catalogue(category: nil)
        } catch {
            errorMessage = "We could not install \(item.title). Please try again."
        }
    }

    func uninstall(_ item: MiniAppItem) async {
        do {
            try await repository.uninstall(id: item.id)
            installs.removeAll { $0.id == item.id }
            installedHashes[item.id] = nil
        } catch {
            errorMessage = "We could not uninstall \(item.title). Please try again."
        }
    }

    func resetForAccountChange() {
        catalogue = []
        installs = []
        installedHashes = [:]
        errorMessage = nil
        isLoading = false
    }
}
