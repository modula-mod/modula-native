import Foundation
import Observation

enum RecapLoadState: Equatable {
    case idle
    case loading
    case loaded
    case unavailable
    case failed(String)
}

/// Year in Review state (P20). One recap per year, cached for the session;
/// cleared on sign-out / account change like the other account-scoped stores.
@MainActor @Observable
final class RecapStore {
    private let repository: any RecapRepository
    private(set) var recap: YearRecap?
    private(set) var state: RecapLoadState = .idle
    private(set) var loadedYear: Int?

    init(repository: any RecapRepository) {
        self.repository = repository
    }

    convenience init(client: GreenfieldClient) {
        self.init(repository: GreenfieldRecapRepository(client: client))
    }

    var currentYear: Int {
        Calendar.current.component(.year, from: Date())
    }

    var isDecember: Bool {
        Calendar.current.component(.month, from: Date()) == 12
    }

    /// Profile entry visibility. In December the recap is seasonal, so the
    /// entry shows even while the server is still preparing it (the viewer
    /// says so honestly). Outside December it appears only once a recap
    /// actually exists for the year.
    var showsEntry: Bool {
        if state == .loaded { return true }
        return isDecember
    }

    func loadIfNeeded(year: Int) async {
        if loadedYear == year, (state == .loaded || state == .loading) { return }
        await refresh(year: year)
    }

    func refresh(year: Int) async {
        state = recap == nil ? .loading : .loaded
        do {
            let value = try await repository.recap(year: year)
            loadedYear = year
            if !value.cards.isEmpty {
                recap = value
                state = .loaded
            } else {
                recap = nil
                state = .unavailable
            }
        } catch is RecapRepositoryError {
            recap = nil
            state = .unavailable
        } catch {
            state = .failed((error as? APIError)?.userFacingMessage ?? "Could not load your year in review.")
        }
    }

    /// Creates (or rotates) the share token for the loaded year's recap and
    /// returns the public share URL. The refreshed recap (with its token)
    /// replaces the cached one, so the viewer's share link appears.
    func createShare() async -> URL? {
        guard let year = loadedYear ?? recap?.year else { return nil }
        do {
            let value = try await repository.createShare(year: year)
            recap = value
            loadedYear = year
            state = .loaded
            return value.shareURL
        } catch {
            return recap?.shareURL
        }
    }

    /// Lightweight probe from the profile screen: loads the current year's
    /// recap once per session so the entry can appear outside December when
    /// a recap exists. No-op after the first probe.
    func checkAvailabilityIfNeeded() async {
        guard state == .idle else { return }
        await refresh(year: currentYear)
    }

    func resetForAccountChange() {
        recap = nil
        state = .idle
        loadedYear = nil
    }
}
