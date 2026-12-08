import Foundation

// MARK: - P9 Stage 1: the effect registry client
//
// Talks to the server effect registry (migration 147, EffectDto in
// packages/api-contracts/src/effects.ts). The contract, as shipped by
// the P9 server PR:
//
//   GET  /v1/effects?limit=50&cursor=…&sort=featured|popular|newest
//        public list, approved only, default sort featured, default
//        limit 20, max 50. Response: { items, nextCursor }.
//   GET  /v1/effects/:id                  public detail; :id is the
//        effectId (UUID) or the slug. Personalises favourited when a
//        session is attached.
//   GET  /v1/me/effects/favourites       signed in, own favourites.
//   POST /v1/effects/:id/favourite        signed in, empty body.
//   DELETE /v1/effects/:id/favourite     signed in.
//   POST /v1/effects/:id/apply            signed in, body
//        { surface: stories | reels | camera } — records a use.
//
// EffectDto shape (fields the client reads; anything else is ignored):
//   { effectId, slug, title, description, category, kind, spec,
//     previewAssetUrl, surfaces, authorHandle, source, sourceModuleId,
//     status, featured, useCount, favouriteCount, favourited,
//     createdAt, updatedAt }
// category is one of colour / light / vintage / mono / mood / portrait
// / seasonal / fun; kind is filter / lut / overlay / frame (derived
// from the spec steps); source is modula / forge; status must be
// approved to be listed. "spec" is the version-1 spec object validated
// by CameraEffectSDK. An item whose spec fails validation is skipped,
// never rendered.
//
// The registry is live in production. Where it is not deployed,
// GET /v1/effects answers 404 and the store
// falls back to the built-in pack — the camera never waits on it.

struct EffectListPage: Sendable {
    var items: [CameraEffect]
    var nextCursor: String?
}

protocol EffectsRepository: Sendable {
    func listEffects(cursor: String?) async throws -> EffectListPage
    func effect(id: String) async throws -> CameraEffect?
    func listFavouriteIDs() async throws -> [String]
    func setFavourite(id: String, favourite: Bool) async throws
    /// Best effort: failures are swallowed by the caller-facing store.
    func recordUse(id: String) async
}

/// Built-ins only, for previews and tests (no network at all).
struct LocalEffectsRepository: EffectsRepository {
    func listEffects(cursor: String?) async throws -> EffectListPage {
        EffectListPage(items: CameraEffect.builtInPack(), nextCursor: nil)
    }

    func effect(id: String) async throws -> CameraEffect? {
        CameraEffect.builtInPack().first { $0.id == id }
    }

    func listFavouriteIDs() async throws -> [String] { [] }

    func setFavourite(id: String, favourite: Bool) async throws {}

    func recordUse(id: String) async {}
}

actor GreenfieldEffectsRepository: EffectsRepository {
    private let client: GreenfieldClient

    init(client: GreenfieldClient) {
        self.client = client
    }

    /// True when the registry simply is not deployed yet (route 404) —
    /// the store treats that as "built-ins only", not as an error.
    nonisolated static func isRegistryUnavailable(_ error: Error) -> Bool {
        if case .rejected(let status, _) = error as? APIError, status == 404 { return true }
        return false
    }

    func listEffects(cursor: String?) async throws -> EffectListPage {
        var path = "/v1/effects?limit=50"
        if let cursor, let encoded = cursor.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) {
            path += "&cursor=\(encoded)"
        }
        let value = try await client.json("GET", path: path)
        let items = (value["items"]?.array ?? value.array ?? []).compactMap(Self.decodeEffect)
        return EffectListPage(items: items, nextCursor: value["nextCursor"]?.string)
    }

    func effect(id: String) async throws -> CameraEffect? {
        let value = try await client.json("GET", path: "/v1/effects/\(Self.pathEscaped(id))")
        return Self.decodeEffect(from: value)
    }

    func listFavouriteIDs() async throws -> [String] {
        let value = try await client.authenticatedJSON("GET", path: "/v1/me/effects/favourites?limit=50", body: nil)
        return (value["items"]?.array ?? value.array ?? []).compactMap { $0["effectId"]?.string }
    }

    func setFavourite(id: String, favourite: Bool) async throws {
        let method = favourite ? "POST" : "DELETE"
        _ = try await client.authenticatedJSON(method, path: "/v1/effects/\(Self.pathEscaped(id))/favourite", body: .object([:]))
    }

    func recordUse(id: String) async {
        _ = try? await client.authenticatedJSON(
            "POST",
            path: "/v1/effects/\(Self.pathEscaped(id))/apply",
            body: .object(["surface": .string("camera")])
        )
    }

    nonisolated private static func pathEscaped(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? value
    }

    /// Tolerant decode: an item missing its effectId, title or kind,
    /// with an unknown kind, a non-approved status, or an invalid spec
    /// is skipped — one bad Forge draft must never break the browser.
    nonisolated static func decodeEffect(from value: JSONValue) -> CameraEffect? {
        guard let effectId = value["effectId"]?.string, !effectId.isEmpty,
              let title = value["title"]?.string, !title.isEmpty,
              let kindRaw = value["kind"]?.string,
              ["filter", "lut", "overlay", "frame"].contains(kindRaw) else { return nil }
        if let status = value["status"]?.string, status != "approved" { return nil }
        guard let specValue = value["spec"], specValue != .null,
              let spec = decodeSpec(from: specValue) else { return nil }
        let category = CameraEffectCategory.fromServer(value["category"]?.string)
        let source: CameraEffectSource = value["source"]?.string == "forge" ? .forge : .builtIn
        let systemImage: String
        switch kindRaw {
        case "lut": systemImage = "square.3.layers.3d"
        case "overlay": systemImage = "square.stack.3d.up"
        case "frame": systemImage = "rectangle.inset.filled"
        default: systemImage = "wand.and.stars"
        }
        let capabilities = (value["capabilities"]?.array ?? []).compactMap { item -> CameraEffectCapability? in
            item.string.flatMap { CameraEffectCapability(rawValue: $0) }
        }
        return CameraEffect(
            id: effectId,
            title: title,
            author: value["authorHandle"]?.string,
            kind: .filter,
            category: category,
            source: source,
            systemImage: systemImage,
            spec: spec,
            serverID: effectId,
            slug: value["slug"]?.string,
            serverKind: kindRaw,
            description: value["description"]?.string,
            specVersion: value["specVersion"]?.int,
            serverCapabilities: capabilities,
            featured: value["featured"]?.bool ?? false
        )
    }

    /// The spec arrives as a nested JSON object. Re-encode it and run
    /// it through the SDK so a bad Forge draft is dropped here.
    nonisolated static func decodeSpec(from value: JSONValue) -> CameraEffectSpec? {
        guard let data = try? JSONSerialization.data(withJSONObject: value.foundation, options: []) else { return nil }
        return try? CameraEffectSDK.decode(data)
    }
}
