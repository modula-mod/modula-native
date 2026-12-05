import Foundation

/// The recap route does not exist yet for this year (server P20 still in
/// flight), or generation has not run for the year. The viewer shows an
/// honest "being prepared" state — never invented numbers.
enum RecapRepositoryError: Error {
    case notAvailable
}

protocol RecapRepository: Sendable {
    /// Fetches the signed-in user's recap for `year`.
    /// Throws `RecapRepositoryError.notAvailable` on a 404.
    func recap(year: Int) async throws -> YearRecap
}

actor GreenfieldRecapRepository: RecapRepository {
    private let client: GreenfieldClient

    init(client: GreenfieldClient) {
        self.client = client
    }

    func recap(year: Int) async throws -> YearRecap {
        do {
            let value = try await client.authenticatedJSON("GET", path: "/v1/recap/\(year)")
            guard let recap = YearRecapDecoder.recap(from: value) else {
                throw APIError.invalidResponse
            }
            return recap
        } catch let error as APIError {
            // Route not yet deployed, or no recap generated for the year.
            if case .rejected(let status, _) = error, status == 404 {
                throw RecapRepositoryError.notAvailable
            }
            throw error
        }
    }
}
