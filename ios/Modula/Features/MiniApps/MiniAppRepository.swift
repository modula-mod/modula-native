import Foundation

/// Repository for P18 Mini Apps + Bots (server: register-miniapps-routes.ts).
protocol MiniAppRepository: Sendable {
    func catalogue(category: String?) async throws -> [MiniAppItem]
    func miniApp(id: String) async throws -> MiniAppItem
    func myInstalls() async throws -> [MiniAppItem]
    func install(id: String) async throws -> (version: String, packageHash: String?)
    func uninstall(id: String) async throws
    func launch(id: String, conversationId: String?) async throws -> MiniAppLaunchGrant
    func sendData(id: String, payloadName: String, data: [String: JSONValue], conversationId: String?) async throws
    func botProfile(botId: String) async throws -> BotProfile
    func reportBot(botId: String, category: String) async throws
    func keyboard(messageId: String) async throws -> (botId: String, keyboard: InlineKeyboard)?
    func recordCallback(botId: String, conversationId: String, messageId: String, callbackData: String) async throws
}

actor GreenfieldMiniAppRepository: MiniAppRepository {
    private let client: GreenfieldClient

    init(client: GreenfieldClient) {
        self.client = client
    }

    func catalogue(category: String?) async throws -> [MiniAppItem] {
        var path = "/v1/miniapps"
        if let category { path += "?category=\(category)" }
        let value = try await client.authenticatedJSON("GET", path: path)
        return value.array?.compactMap(MiniAppItem.decode) ?? []
    }

    func miniApp(id: String) async throws -> MiniAppItem {
        let value = try await client.authenticatedJSON("GET", path: "/v1/miniapps/\(id)")
        guard let item = MiniAppItem.decode(from: value) else { throw APIError.invalidResponse }
        return item
    }

    func myInstalls() async throws -> [MiniAppItem] {
        let value = try await client.authenticatedJSON("GET", path: "/v1/me/miniapps")
        return value.array?.compactMap(MiniAppItem.decode) ?? []
    }

    func install(id: String) async throws -> (version: String, packageHash: String?) {
        let value = try await client.authenticatedJSON("POST", path: "/v1/miniapps/\(id)/install", body: .object([:]))
        return (value["version"]?.string ?? "", value["packageHash"]?.string)
    }

    func uninstall(id: String) async throws {
        _ = try await client.authenticatedJSON("DELETE", path: "/v1/miniapps/\(id)/install")
    }

    func launch(id: String, conversationId: String?) async throws -> MiniAppLaunchGrant {
        var body: [String: JSONValue] = [:]
        if let conversationId { body["conversationId"] = .string(conversationId) }
        let value = try await client.authenticatedJSON("POST", path: "/v1/miniapps/\(id)/launch", body: .object(body))
        guard let grant = MiniAppLaunchGrant.decode(from: value) else { throw APIError.invalidResponse }
        return grant
    }

    func sendData(id: String, payloadName: String, data: [String: JSONValue], conversationId: String?) async throws {
        var body: [String: JSONValue] = ["payloadName": .string(payloadName), "data": .object(data)]
        if let conversationId { body["conversationId"] = .string(conversationId) }
        _ = try await client.authenticatedJSON("POST", path: "/v1/miniapps/\(id)/send-data", body: .object(body))
    }

    func botProfile(botId: String) async throws -> BotProfile {
        let value = try await client.authenticatedJSON("GET", path: "/v1/bots/\(botId)")
        guard let profile = BotProfile.decode(from: value) else { throw APIError.invalidResponse }
        return profile
    }

    /// Report a bot from its profile (design sections 4.3 and 9): reports go
    /// to the same moderation queue as everything else. The reports route
    /// has no bot target type, so the bot is reported under "other" with its
    /// id as the target.
    func reportBot(botId: String, category: String) async throws {
        _ = try await client.authenticatedJSON("POST", path: "/v1/reports", body: .object([
            "targetType": .string("other"),
            "targetId": .string(botId),
            "category": .string(category),
            "details": .string("Bot reported from its profile in the app."),
        ]))
    }

    func keyboard(messageId: String) async throws -> (botId: String, keyboard: InlineKeyboard)? {
        do {
            let value = try await client.authenticatedJSON("GET", path: "/v1/bot-messages/\(messageId)/keyboard")
            guard let botId = value["botId"]?.string,
                  let keyboard = InlineKeyboard.decode(from: value["inlineKeyboard"] ?? .null) else { return nil }
            return (botId, keyboard)
        } catch let error as APIError {
            if case .rejected(let status, _) = error, status == 404 { return nil }
            throw error
        }
    }

    func recordCallback(botId: String, conversationId: String, messageId: String, callbackData: String) async throws {
        _ = try await client.authenticatedJSON("POST", path: "/v1/bots/\(botId)/callbacks", body: .object([
            "conversationId": .string(conversationId),
            "messageId": .string(messageId),
            "callbackData": .string(callbackData),
        ]))
    }
}
