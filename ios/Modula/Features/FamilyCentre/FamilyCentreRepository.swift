import Foundation

/// P17 — Teen Accounts + Family Centre: server access.
///
/// Thin wrapper over GreenfieldClient. Every call is authenticated; the
/// repository does no policy work — thresholds, defaults and offered
/// options all come from the server payloads (see FamilyCentreModels).
/// A 404 on the root reads means the server has not shipped the P17
/// routes yet (migration 153, built in parallel); the store maps that to
/// the honest "not available yet" state instead of inventing data.
protocol FamilyCentreRepository: Sendable {
    func teenSafetyStatus() async throws -> TeenSafetyStatus
    func updateTeenSafety(_ patch: TeenSafetyPatch) async throws -> TeenSafetyStatus
    func familyLinks() async throws -> FamilyLinksPage
    func linkTeen(handle: String) async throws -> FamilyLink
    func respondToInvite(linkId: String, accept: Bool) async throws -> FamilyLink
    func unlink(linkId: String) async throws
    func dashboard(linkId: String, days: Int) async throws -> FamilyDashboard
    func updateLimits(linkId: String, patch: FamilyLimitsPatch) async throws -> FamilyLink
    func reportOnBehalf(linkId: String, draft: FamilyReportDraft) async throws
}

actor GreenfieldFamilyCentreRepository: FamilyCentreRepository {
    private let client: GreenfieldClient

    init(client: GreenfieldClient) {
        self.client = client
    }

    func teenSafetyStatus() async throws -> TeenSafetyStatus {
        let value = try await client.authenticatedJSON("GET", path: "/v1/me/teen-safety")
        guard let status = FamilyCentrePayloadDecoder.status(from: value) else {
            throw APIError.invalidResponse
        }
        return status
    }

    func updateTeenSafety(_ patch: TeenSafetyPatch) async throws -> TeenSafetyStatus {
        let value = try await client.authenticatedJSON("PATCH", path: "/v1/me/teen-safety", body: patch.json)
        guard let status = FamilyCentrePayloadDecoder.status(from: value) else {
            throw APIError.invalidResponse
        }
        return status
    }

    func familyLinks() async throws -> FamilyLinksPage {
        let value = try await client.authenticatedJSON("GET", path: "/v1/family/links")
        return FamilyCentrePayloadDecoder.links(from: value)
    }

    func linkTeen(handle: String) async throws -> FamilyLink {
        let trimmed = handle.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "@"))
        let value = try await client.authenticatedJSON(
            "POST", path: "/v1/family/links",
            body: .object(["teenHandle": .string(trimmed)])
        )
        let linkValue = value["link"] ?? value
        guard let link = FamilyCentrePayloadDecoder.linkValue(linkValue) else {
            throw APIError.invalidResponse
        }
        return link
    }

    func respondToInvite(linkId: String, accept: Bool) async throws -> FamilyLink {
        let action = accept ? "accept" : "decline"
        let value = try await client.authenticatedJSON(
            "POST", path: "/v1/family/links/\(Self.pathEscaped(linkId))/\(action)"
        )
        let linkValue = value["link"] ?? value
        guard let link = FamilyCentrePayloadDecoder.linkValue(linkValue) else {
            throw APIError.invalidResponse
        }
        return link
    }

    func unlink(linkId: String) async throws {
        _ = try await client.authenticatedJSON("DELETE", path: "/v1/family/links/\(Self.pathEscaped(linkId))")
    }

    func dashboard(linkId: String, days: Int) async throws -> FamilyDashboard {
        let value = try await client.authenticatedJSON(
            "GET", path: "/v1/family/links/\(Self.pathEscaped(linkId))/dashboard?days=\(days)"
        )
        guard let dashboard = FamilyCentrePayloadDecoder.dashboard(from: value, linkId: linkId) else {
            throw APIError.invalidResponse
        }
        return dashboard
    }

    func updateLimits(linkId: String, patch: FamilyLimitsPatch) async throws -> FamilyLink {
        let value = try await client.authenticatedJSON(
            "PATCH", path: "/v1/family/links/\(Self.pathEscaped(linkId))/limits", body: patch.json
        )
        let linkValue = value["link"] ?? value
        guard let link = FamilyCentrePayloadDecoder.linkValue(linkValue) else {
            throw APIError.invalidResponse
        }
        return link
    }

    func reportOnBehalf(linkId: String, draft: FamilyReportDraft) async throws {
        _ = try await client.authenticatedJSON(
            "POST", path: "/v1/family/links/\(Self.pathEscaped(linkId))/reports", body: draft.json
        )
    }

    private static func pathEscaped(_ raw: String) -> String {
        raw.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? raw
    }
}
