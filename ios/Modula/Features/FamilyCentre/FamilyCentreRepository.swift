import Foundation

/// P17 — Teen Accounts + Family Centre: server access.
///
/// Thin wrapper over GreenfieldClient. Every call is authenticated; the
/// repository does no policy work — thresholds, defaults and offered
/// options all come from the server payloads (see FamilyCentreModels).
/// A 404 on the root reads means the server has not shipped the P17
/// routes yet; the store maps that to the honest "not available yet"
/// state instead of inventing data.
protocol FamilyCentreRepository: Sendable {
    func capabilities() async throws -> TeenSafetyCapabilities
    func age() async throws -> TeenAge
    func setDateOfBirth(_ dateOfBirth: String) async throws -> TeenAge
    func teenSafetySettings() async throws -> TeenSafetySettings
    func updateTeenSafety(_ patch: TeenSafetySettingsPatch) async throws -> TeenSafetySettings
    func familyLinks() async throws -> FamilyLinksPage
    func linkTeen(handle: String) async throws -> FamilyLink
    func respondToInvite(linkId: String, accept: Bool) async throws -> FamilyLink
    func revokeLink(linkId: String) async throws -> FamilyLink
    func children() async throws -> [FamilyChild]
    func childSummary(teenActorId: String) async throws -> FamilyChildSummary
    func updateChildLimits(teenActorId: String, patch: TeenSafetySettingsPatch) async throws -> TeenSafetySettings
    func setAllowPublicProfile(teenActorId: String, allowed: Bool) async throws -> TeenSafetySettings
    /// Resolves a handle to the profile id a `targetType: "profile"`
    /// report expects as `targetId`.
    func resolveProfileId(handle: String) async throws -> String
    func fileReport(_ draft: FamilyReportDraft) async throws
}

actor GreenfieldFamilyCentreRepository: FamilyCentreRepository {
    private let client: GreenfieldClient

    init(client: GreenfieldClient) {
        self.client = client
    }

    func capabilities() async throws -> TeenSafetyCapabilities {
        let value = try await client.authenticatedJSON("GET", path: "/v1/safety/capabilities")
        return FamilyCentrePayloadDecoder.capabilities(from: value)
    }

    func age() async throws -> TeenAge {
        let value = try await client.authenticatedJSON("GET", path: "/v1/accounts/me/age")
        guard let age = FamilyCentrePayloadDecoder.age(from: value) else {
            throw APIError.invalidResponse
        }
        return age
    }

    func setDateOfBirth(_ dateOfBirth: String) async throws -> TeenAge {
        let value = try await client.authenticatedJSON(
            "POST", path: "/v1/accounts/me/date-of-birth",
            body: .object(["dateOfBirth": .string(dateOfBirth)])
        )
        guard let age = FamilyCentrePayloadDecoder.age(from: value) else {
            throw APIError.invalidResponse
        }
        return age
    }

    func teenSafetySettings() async throws -> TeenSafetySettings {
        let value = try await client.authenticatedJSON("GET", path: "/v1/safety/me/settings")
        guard let settings = FamilyCentrePayloadDecoder.settingsValue(value) else {
            throw APIError.invalidResponse
        }
        return settings
    }

    func updateTeenSafety(_ patch: TeenSafetySettingsPatch) async throws -> TeenSafetySettings {
        let value = try await client.authenticatedJSON(
            "PATCH", path: "/v1/safety/me/settings", body: patch.json
        )
        guard let settings = FamilyCentrePayloadDecoder.settingsValue(value) else {
            throw APIError.invalidResponse
        }
        return settings
    }

    func familyLinks() async throws -> FamilyLinksPage {
        let value = try await client.authenticatedJSON("GET", path: "/v1/family-centre/links")
        return FamilyCentrePayloadDecoder.links(from: value)
    }

    func linkTeen(handle: String) async throws -> FamilyLink {
        let trimmed = handle.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "@"))
        let value = try await client.authenticatedJSON(
            "POST", path: "/v1/family-centre/links",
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
            "POST", path: "/v1/family-centre/links/\(Self.pathEscaped(linkId))/\(action)"
        )
        let linkValue = value["link"] ?? value
        guard let link = FamilyCentrePayloadDecoder.linkValue(linkValue) else {
            throw APIError.invalidResponse
        }
        return link
    }

    func revokeLink(linkId: String) async throws -> FamilyLink {
        let value = try await client.authenticatedJSON(
            "POST", path: "/v1/family-centre/links/\(Self.pathEscaped(linkId))/revoke"
        )
        let linkValue = value["link"] ?? value
        guard let link = FamilyCentrePayloadDecoder.linkValue(linkValue) else {
            throw APIError.invalidResponse
        }
        return link
    }

    func children() async throws -> [FamilyChild] {
        let value = try await client.authenticatedJSON("GET", path: "/v1/family-centre/children")
        return FamilyCentrePayloadDecoder.children(from: value)
    }

    func childSummary(teenActorId: String) async throws -> FamilyChildSummary {
        let value = try await client.authenticatedJSON(
            "GET", path: "/v1/family-centre/children/\(Self.pathEscaped(teenActorId))/summary"
        )
        guard let summary = FamilyCentrePayloadDecoder.summary(from: value) else {
            throw APIError.invalidResponse
        }
        return summary
    }

    func updateChildLimits(teenActorId: String, patch: TeenSafetySettingsPatch) async throws -> TeenSafetySettings {
        let value = try await client.authenticatedJSON(
            "PATCH", path: "/v1/family-centre/children/\(Self.pathEscaped(teenActorId))/limits",
            body: patch.json
        )
        guard let settings = FamilyCentrePayloadDecoder.settingsValue(value) else {
            throw APIError.invalidResponse
        }
        return settings
    }

    func setAllowPublicProfile(teenActorId: String, allowed: Bool) async throws -> TeenSafetySettings {
        let value = try await client.authenticatedJSON(
            "POST", path: "/v1/family-centre/children/\(Self.pathEscaped(teenActorId))/allow-public-profile",
            body: .object(["allowed": .bool(allowed)])
        )
        guard let settings = FamilyCentrePayloadDecoder.settingsValue(value) else {
            throw APIError.invalidResponse
        }
        return settings
    }

    func resolveProfileId(handle: String) async throws -> String {
        let trimmed = handle.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "@"))
        let value = try await client.authenticatedJSON(
            "GET", path: "/v1/profiles/\(Self.pathEscaped(trimmed))"
        )
        guard let profileId = FamilyCentrePayloadDecoder.resolvedProfileId(from: value) else {
            throw APIError.invalidResponse
        }
        return profileId
    }

    func fileReport(_ draft: FamilyReportDraft) async throws {
        _ = try await client.authenticatedJSON("POST", path: "/v1/reports", body: draft.json)
    }

    private static func pathEscaped(_ raw: String) -> String {
        raw.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? raw
    }
}
