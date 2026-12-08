import Foundation

/// No recap exists for this year yet (the server answers 404 — account or
/// recap not found). The viewer shows an honest "being prepared" state —
/// never invented numbers.
enum RecapRepositoryError: Error {
    case notAvailable
}

protocol RecapRepository: Sendable {
    /// Fetches the signed-in user's recap for `year`
    /// (GET /v1/me/recap/:year, generate-or-read).
    /// Throws `RecapRepositoryError.notAvailable` on a 404.
    func recap(year: Int) async throws -> YearRecap

    /// Creates (or rotates) the share token for the year's recap
    /// (POST /v1/me/recap/:year/share) and returns the refreshed recap,
    /// whose shareToken is now set.
    func createShare(year: Int) async throws -> YearRecap
}

actor GreenfieldRecapRepository: RecapRepository {
    private let client: GreenfieldClient

    init(client: GreenfieldClient) {
        self.client = client
    }

    func recap(year: Int) async throws -> YearRecap {
        try await fetch(method: "GET", path: "/v1/me/recap/\(year)")
    }

    func createShare(year: Int) async throws -> YearRecap {
        try await fetch(method: "POST", path: "/v1/me/recap/\(year)/share")
    }

    private func fetch(method: String, path: String) async throws -> YearRecap {
        do {
            let value = try await client.authenticatedJSON(method, path: path)
            guard let recap = YearRecapDecoder.recap(from: value) else {
                throw APIError.invalidResponse
            }
            return recap
        } catch let error as APIError {
            if case .rejected(let status, _) = error, status == 404 {
                throw RecapRepositoryError.notAvailable
            }
            throw error
        }
    }
}
