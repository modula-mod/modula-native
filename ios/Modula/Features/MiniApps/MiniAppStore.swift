import Foundation
import Observation

/// Find 773: what the Apps catalogue may honestly say. Loading,
/// failed and empty are separate cases, so a list that never arrived
/// can never render as "nothing has been published yet", and content
/// already on screen is never swapped away by a failed refresh.
enum MiniAppCataloguePresentation: Equatable {
    case loading
    case failed(String)
    case empty
    case content

    static func resolve(isLoading: Bool, hasLoaded: Bool, loadError: String?, isEmpty: Bool) -> Self {
        if !isEmpty { return .content }
        if isLoading || (!hasLoaded && loadError == nil) { return .loading }
        if let loadError { return .failed(loadError) }
        return .empty
    }
}

/// P18 Mini Apps state: the Apps catalogue, the account's installs, and
/// the pinned package hash recorded at install time (the host compares it
/// against the launch grant before anything renders — design 6.1).
@MainActor @Observable
final class MiniAppStore {
    private let repository: any MiniAppRepository
    private(set) var catalogue: [MiniAppItem] = []
    private(set) var installs: [MiniAppItem] = []
    private(set) var isLoading = false
    /// True only once the catalogue itself has really answered, so an
    /// empty list is a fact rather than a failure in disguise.
    private(set) var catalogueLoaded = false
    /// The catalogue request's own failure, kept apart from install
    /// and uninstall errors so neither can masquerade as the other.
    private(set) var catalogueLoadError: String?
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
        catalogueLoadError = nil
        // Two requests, two truths: the catalogue answering is what
        // makes an empty list honest, and a failed installs request
        // must not turn a real catalogue into a failed one.
        do {
            catalogue = try await repository.catalogue(category: nil)
            catalogueLoaded = true
        } catch {
            catalogueLoadError = "The Apps catalogue couldn’t be loaded, so modula can’t say whether anything is here yet."
        }
        do {
            installs = try await repository.myInstalls()
            for item in installs {
                if let hash = item.packageHash { installedHashes[item.id] = hash }
            }
        } catch {
            if catalogueLoadError == nil {
                errorMessage = "Your installed Apps couldn’t be loaded, so that part of this list may be missing."
            }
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
        catalogueLoaded = false
        catalogueLoadError = nil
        errorMessage = nil
        isLoading = false
    }
}
