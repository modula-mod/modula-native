import Foundation

/// Governed-intelligence (GAI-01) endpoints, per the native contract in the
/// PR #220 report (`~/workspace/all-builds/04-intelligence-ui.md`).
///
/// The client always passes `limit`, so a server with PR #220 returns the
/// paginated shape; an older server returns the historical bare array, which
/// `IntelligenceListPage.parse` accepts as a single page. The approvals queue
/// (`GET /v1/intelligence/approvals`) does not exist before PR #220 — callers
/// treat its 404 as "not available on this server", never as an empty queue.
///
/// Start/approve are synchronous on the server (30s budget); they use a 70s
/// timeout and the caller must not poll while waiting.

extension GreenfieldClient {
    private static func intelligenceQuery(_ params: [(String, String?)]) -> String {
        let query = params.compactMap { key, value -> String? in
            guard let value, !value.isEmpty else { return nil }
            let encoded = value.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? value
            return "\(key)=\(encoded)"
        }.joined(separator: "&")
        return query.isEmpty ? "" : "?\(query)"
    }

    func listIntelligenceMissions(
        status: String? = nil, limit: Int = 25, cursor: String? = nil
    ) async throws -> IntelligenceListPage<IntelligenceMission> {
        let path = "/v1/intelligence/missions" + Self.intelligenceQuery([
            ("status", status), ("limit", String(limit)), ("cursor", cursor),
        ])
        let value = try await authenticatedJSON("GET", path: path)
        return IntelligenceListPage.parse(value, item: IntelligenceMission.from)
    }

    func createIntelligenceMission(objective: String) async throws -> IntelligenceMission {
        let body: JSONValue = .object(["objective": .string(objective)])
        let value = try await authenticatedJSON("POST", path: "/v1/intelligence/missions", body: body)
        guard let mission = IntelligenceMission.from(value) else { throw APIError.invalidResponse }
        return mission
    }

    func intelligenceMissionDetail(id: String) async throws -> IntelligenceMissionDetail {
        let value = try await authenticatedJSON("GET", path: "/v1/intelligence/missions/\(id)")
        guard let detail = IntelligenceMissionDetail.from(value) else { throw APIError.invalidResponse }
        return detail
    }

    func startIntelligenceMission(id: String) async throws -> IntelligenceMissionDetail {
        let value = try await authenticatedJSON(
            "POST", path: "/v1/intelligence/missions/\(id)/start", timeout: 70
        )
        guard let detail = IntelligenceMissionDetail.from(value) else { throw APIError.invalidResponse }
        return detail
    }

    func cancelIntelligenceMission(id: String) async throws -> IntelligenceMissionDetail {
        let value = try await authenticatedJSON("POST", path: "/v1/intelligence/missions/\(id)/cancel")
        guard let detail = IntelligenceMissionDetail.from(value) else { throw APIError.invalidResponse }
        return detail
    }

    func listIntelligenceApprovals(
        status: String = "pending", limit: Int = 25, cursor: String? = nil
    ) async throws -> IntelligenceListPage<IntelligenceApprovalQueueItem> {
        let path = "/v1/intelligence/approvals" + Self.intelligenceQuery([
            ("status", status), ("limit", String(limit)), ("cursor", cursor),
        ])
        let value = try await authenticatedJSON("GET", path: path)
        return IntelligenceListPage.parse(value, item: IntelligenceApprovalQueueItem.from)
    }

    func approveIntelligenceApproval(missionId: String, approvalId: String) async throws -> IntelligenceMissionDetail {
        let value = try await authenticatedJSON(
            "POST",
            path: "/v1/intelligence/missions/\(missionId)/approvals/\(approvalId)/approve",
            timeout: 70
        )
        guard let detail = IntelligenceMissionDetail.from(value) else { throw APIError.invalidResponse }
        return detail
    }

    /// Reject returns the bare mission, not full detail (known asymmetry);
    /// callers re-fetch detail afterwards.
    func rejectIntelligenceApproval(missionId: String, approvalId: String) async throws -> IntelligenceMission {
        let value = try await authenticatedJSON(
            "POST",
            path: "/v1/intelligence/missions/\(missionId)/approvals/\(approvalId)/reject"
        )
        guard let mission = IntelligenceMission.from(value) else { throw APIError.invalidResponse }
        return mission
    }

    /// Re-run a proposal. Only a retry on a failed execution is exposed in
    /// the UI; a completed proposal replays idempotently.
    func executeIntelligenceProposal(missionId: String, proposalId: String) async throws -> JSONValue {
        try await authenticatedJSON(
            "POST",
            path: "/v1/intelligence/missions/\(missionId)/proposals/\(proposalId)/execute"
        )
    }

    func intelligenceMissionLedger(
        id: String, limit: Int = 50, order: String = "desc", cursor: String? = nil
    ) async throws -> IntelligenceListPage<IntelligenceLedgerEvent> {
        let path = "/v1/intelligence/missions/\(id)/ledger" + Self.intelligenceQuery([
            ("limit", String(limit)), ("order", order), ("cursor", cursor),
        ])
        let value = try await authenticatedJSON("GET", path: path)
        return IntelligenceListPage.parse(value, item: IntelligenceLedgerEvent.from)
    }

    /// Evidence is empty in practice (AKI receives no evidence in the live
    /// path); the UI renders the empty state honestly.
    func intelligenceMissionEvidence(id: String) async throws -> [JSONValue] {
        let value = try await authenticatedJSON("GET", path: "/v1/intelligence/missions/\(id)/evidence")
        return value.array ?? []
    }
}
