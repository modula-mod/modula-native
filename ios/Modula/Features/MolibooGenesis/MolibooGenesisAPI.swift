import Foundation

// MARK: - Moliboo Genesis API (thin client, same style as MolibooGameAPI)
//
// Only real, server-backed routes; every response is decoded from the server
// and nothing is invented locally. All calls go through
// `GreenfieldClient.authenticatedJSON`, so the envelope
// `{ok, data, error:{code, details}}`, the 401 → shared-refresh → single
// retry contract, and the step-up rule (never refresh or sign out on
// `STEP_UP_REQUIRED`) are all inherited from GreenfieldClient — this file
// adds no auth logic of its own.
//
// VERIFIED CONTRACT (modula-latest @ 4cfa1101, 2026-12-08 —
// register-moliboo-genesis-routes.ts + moliboo-genesis/service.ts):
//
//   GET  /v1/me/moliboo/genesis        (capability social:read)
//        → data: the companion object spread at top level, plus
//          reveal: { isNew, bornAt, certificateRegistryId }.
//        The server births the companion at registration (best-effort) and
//        backfills on this first read for older accounts — it never 404s,
//        so a nil here only comes from a legacy/foreign payload shape.
//        The client never generates a companion locally.
//   POST /v1/me/moliboo/genesis/name   (capability profile:customize)
//        Body schema is { name } ONLY (additionalProperties: false,
//        1–80 chars) — an extra body field is a 400. Retry safety comes
//        from the Idempotency-Key HEADER overload instead.
//        → data: the updated companion (same shape as above).
//        Renaming never changes the registry ID, birth date or certificate.
//   GET  /v1/me/moliboo/certificates   (capability social:read)
//        → data: { certificates: [<certificate>] } (singular "moliboo").
//   GET  /v1/moliboos/certificates/:id  (PUBLIC — the QR target)
//        → data: { certificate: <certificate>, verification:
//                  { recordValid, signatureStatus, signatureValid,
//                    verified } }. Called via publicJSON.
//
// Private memory is never sent or received here (§7.3): no memory, no
// credentials, no connected-account data appears in any of these payloads.
struct MolibooGenesisAPI: Sendable {
    let client: GreenfieldClient

    enum Path {
        static let genesis = "/v1/me/moliboo/genesis"
        static let reveal = "/v1/me/moliboo/genesis/reveal"
        static let name = "/v1/me/moliboo/genesis/name"
        static let certificates = "/v1/me/moliboo/certificates"
        static func certificate(_ id: String) -> String { "/v1/moliboos/certificates/\(id)" }
    }

    private func key() -> String { "ios-\(UUID().uuidString.lowercased())" }

    /// The account's Genesis companion, or nil when none has been born yet
    /// (server 404). Any other failure throws so the UI can show retry.
    func genesis() async throws -> MolibooGenesisCompanion? {
        do {
            let value = try await client.authenticatedJSON("GET", path: Path.genesis)
            if let inner = value["genesis"], inner != .null {
                return MolibooGenesisCompanion(json: inner)
            }
            if value["registryId"]?.string != nil || value["registryID"]?.string != nil {
                return MolibooGenesisCompanion(json: value)
            }
            return nil
        } catch let error as APIError where error.code == "GENESIS_NOT_FOUND" {
            return nil
        } catch APIError.rejected(404, _) {
            return nil
        }
    }

    /// Stamps the reveal server-side (Presence S6): POST
    /// /v1/me/moliboo/genesis/reveal records that the owner has seen
    /// their companion — the server stamps `revealed_at` exactly once
    /// and replays return the original stamp unchanged. The response
    /// mirrors the GET genesis shape (with `reveal.revealedAt`); the
    /// returned companion replaces local state when it decodes. The
    /// reveal flow must never depend on the stamp having been written
    /// before this call — this call IS the write.
    func reveal() async throws -> MolibooGenesisCompanion? {
        let value = try await client.authenticatedJSON("POST", path: Path.reveal, body: .object([:]))
        if let inner = value["genesis"], inner != .null {
            return MolibooGenesisCompanion(json: inner)
        }
        return MolibooGenesisCompanion(json: value)
    }

    /// Names (or renames) the Genesis companion. The server validates the
    /// name; a validation failure surfaces as APIError for the UI to show.
    /// The returned companion replaces local state — no optimistic name.
    func name(_ name: String) async throws -> MolibooGenesisCompanion {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        // The server schema allows ONLY `name` in the body; the
        // idempotency key travels as a header via this overload.
        let body: JSONValue = .object(["name": .string(trimmed)])
        let value = try await client.authenticatedJSON("POST", path: Path.name, body: body, idempotencyKey: key())
        if let inner = value["genesis"], inner != .null,
           let companion = MolibooGenesisCompanion(json: inner) {
            return companion
        }
        guard let companion = MolibooGenesisCompanion(json: value) else {
            throw APIError.invalidResponse
        }
        return companion
    }

    /// The account's certificates, newest first when the server orders them
    /// so. Empty when the Registry has issued none yet — not an error.
    func certificates() async throws -> [MolibooGenesisCertificate] {
        let value = try await client.authenticatedJSON("GET", path: Path.certificates)
        let list = value["items"]?.array ?? value["certificates"]?.array ?? value.array ?? []
        return list.compactMap(MolibooGenesisCertificate.init(json:))
    }

    /// One certificate by id, via the PUBLIC verification route (the
    /// QR-code target — registry facts only, no auth). 404 → nil
    /// (unknown id); other failures throw.
    func certificate(id: String) async throws -> MolibooGenesisCertificate? {
        do {
            let value = try await client.publicJSON("GET", path: Path.certificate(id))
            // Decode the WHOLE payload, never the certificate sub-object
            // alone: the sibling `verification` object carries the
            // Registry's verdict (`signatureStatus`), which can be
            // "invalid" while the certificate DTO still says
            // `signatureState` "signed". Dropping it would show a failed
            // verification as signed. See
            // `MolibooGenesisCertificate(publicVerificationJSON:)`.
            return MolibooGenesisCertificate(publicVerificationJSON: value)
        } catch APIError.rejected(404, _) {
            return nil
        }
    }
}
