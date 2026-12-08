import Foundation

// MARK: - P16 In-feed Moliboo assistant API (thin client)
//
// Server contract (modula-latest, P16 server PR — src/ai/routes.ts +
// src/ai/in-feed-assistant-service.ts):
//
//   GET  /v1/ai/in-feed/capability
//        → data: { available, state, molibooName, allowRemoteCloud,
//                  providerId, modelId, capabilities }
//        state is one of ready / gateway-disabled / not-born /
//        cloud-opt-in-required / no-model-available. The client offers
//        executions only when the server says the assistant can
//        actually answer — never on a guess (design §5.3). In the
//        cloud-opt-in-required and not-born states the entry points
//        still render, in a form that leads to the honest explanation
//        (and, for opt-in, the one-tap enable) instead of disappearing
//        (design §5.3 point 3, §6.3).
//   POST /v1/ai/in-feed/posts/:postId/summarise
//        → data: { status: answered|empty, summary, replyCount,
//                  includedReplyCount, truncated, executionId, modelId }
//   POST /v1/ai/in-feed/posts/:postId/ask   body { question, history?, conversationId? }
//        → data: { answer, executionId, modelId, truncated }
//   POST /v1/ai/in-feed/captions            body { draftText?, mediaKind, altText? }
//        → data: { options: [{tone, text}], hashtags, executionId, modelId }
//   POST /v1/ai/preferences                 body { allowRemoteCloud }
//        → the account's AI preferences (the cloud opt-in, design §6.3).
//
// Every answer comes from the real gateway path on the server. This
// client invents nothing: failures throw and the UI shows the honest
// state (quota, opt-in, not-born, unavailable) instead of sample text.
// The Nodus R7 local model is not used anywhere here — it failed its
// promotion gates (design §7.1); the backing model is whatever the
// gateway resolves server-side.

struct InFeedCapability: Sendable, Equatable {
    enum State: String, Sendable {
        case ready
        case gatewayDisabled = "gateway-disabled"
        case notBorn = "not-born"
        case cloudOptInRequired = "cloud-opt-in-required"
        case noModelAvailable = "no-model-available"
        case unknown
    }

    var available: Bool
    var state: State
    var molibooName: String?
    var allowRemoteCloud: Bool
    var providerId: String?
    var modelId: String?

    init(json: JSONValue) {
        available = json["available"]?.bool ?? false
        state = State(rawValue: json["state"]?.string ?? "") ?? .unknown
        molibooName = json["molibooName"]?.string
        allowRemoteCloud = json["allowRemoteCloud"]?.bool ?? false
        providerId = json["providerId"]?.string
        modelId = json["modelId"]?.string
    }
}

struct InFeedSummary: Sendable, Equatable {
    var isEmpty: Bool
    var text: String?
    var replyCount: Int
    var includedReplyCount: Int
    var truncated: Bool

    init(json: JSONValue) {
        isEmpty = json["status"]?.string == "empty"
        text = json["summary"]?.string
        replyCount = json["replyCount"]?.int ?? 0
        includedReplyCount = json["includedReplyCount"]?.int ?? 0
        truncated = json["truncated"]?.bool ?? false
    }
}

struct InFeedAnswer: Sendable, Equatable {
    var text: String
    var truncated: Bool

    init(json: JSONValue) {
        text = json["answer"]?.string ?? ""
        truncated = json["truncated"]?.bool ?? false
    }
}

struct InFeedCaptionOption: Sendable, Equatable, Identifiable {
    var tone: String
    var text: String
    var id: String { tone + ":" + text }
}

struct InFeedCaptions: Sendable, Equatable {
    var options: [InFeedCaptionOption]
    var hashtags: [String]

    init(json: JSONValue) {
        options = (json["options"]?.array ?? []).compactMap { option in
            guard let text = option["text"]?.string, !text.isEmpty else { return nil }
            return InFeedCaptionOption(tone: option["tone"]?.string ?? "plain", text: text)
        }
        hashtags = (json["hashtags"]?.array ?? []).compactMap { $0.string }
    }
}

struct InFeedAssistantAPI: Sendable {
    let client: GreenfieldClient

    enum Path {
        static let capability = "/v1/ai/in-feed/capability"
        static let captions = "/v1/ai/in-feed/captions"
        static let preferences = "/v1/ai/preferences"
        static func summarise(_ postID: String) -> String { "/v1/ai/in-feed/posts/\(escape(postID))/summarise" }
        static func ask(_ postID: String) -> String { "/v1/ai/in-feed/posts/\(escape(postID))/ask" }
        private static func escape(_ value: String) -> String {
            value.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? value
        }
    }

    func capability() async throws -> InFeedCapability {
        let value = try await client.authenticatedJSON("GET", path: Path.capability)
        return InFeedCapability(json: value)
    }

    func summarise(postID: String) async throws -> InFeedSummary {
        let value = try await client.authenticatedJSON("POST", path: Path.summarise(postID), body: .object([:]))
        return InFeedSummary(json: value)
    }

    func ask(postID: String, question: String, history: [(role: String, content: String)], conversationId: String?) async throws -> InFeedAnswer {
        var body: [String: JSONValue] = ["question": .string(question)]
        if let conversationId { body["conversationId"] = .string(conversationId) }
        if !history.isEmpty {
            body["history"] = .array(history.map { turn in
                .object(["role": .string(turn.role), "content": .string(turn.content)])
            })
        }
        let value = try await client.authenticatedJSON("POST", path: Path.ask(postID), body: .object(body))
        return InFeedAnswer(json: value)
    }

    func captions(draftText: String, mediaKind: String, altText: String?) async throws -> InFeedCaptions {
        var body: [String: JSONValue] = ["mediaKind": .string(mediaKind)]
        if !draftText.isEmpty { body["draftText"] = .string(draftText) }
        if let altText, !altText.isEmpty { body["altText"] = .string(altText) }
        let value = try await client.authenticatedJSON("POST", path: Path.captions, body: .object(body))
        return InFeedCaptions(json: value)
    }

    /// The cloud opt-in (design §6.3): reversible at any time from the
    /// assistant surfaces themselves. Turning it off makes the
    /// capability endpoint report cloud-opt-in-required again, so the
    /// entry points stop offering executions and show the opt-in
    /// explanation instead.
    func setAllowRemoteCloud(_ allowed: Bool) async throws {
        _ = try await client.authenticatedJSON("POST", path: Path.preferences, body: .object([
            "allowRemoteCloud": .bool(allowed),
        ]))
    }
}

/// Maps a gateway failure to the honest user-facing state for the
/// assistant surfaces (design §4.6). No message here pretends an answer
/// exists when the gateway could not produce one, and every state is
/// reachable only from its true cause:
///
/// - quotaExceeded: only the server's quota / concurrency codes.
/// - capabilityDisabled: only CAPABILITY_DISABLED. The server uses
///   that one code for several distinct refusals (gateway disabled, no
///   model resolving under the account's preferences, and its
///   companion check), so the message stays at what the code actually
///   proves — the capability is disabled — and never claims a cause
///   the code cannot distinguish. In particular it is NOT evidence
///   that no Moliboo was born: not-born is known only from the
///   capability endpoint's state, never inferred from an execution
///   failure, so no error maps to a not-born message here.
/// - cloudOptInRequired / noModelAvailable: likewise known only from
///   the capability endpoint's state (rendered by
///   InFeedCapabilityStateView); no execution error is mapped onto
///   them, because no distinct server code carries them.
/// - emptyAnswer: the execution completed but returned no text; the
///   UI shows this instead of appending a blank assistant message.
/// - notFound / forbidden: only their own server codes.
/// - unavailable: everything else, with the client's generic wording.
enum InFeedFailure: Equatable, Sendable {
    case quotaExceeded
    case capabilityDisabled
    case cloudOptInRequired
    case noModelAvailable
    case emptyAnswer
    case forbidden(String)
    case notFound
    case unavailable(String)

    init(error: Error) {
        guard let apiError = error as? APIError, case .rejected(_, let code) = apiError else {
            self = .unavailable((error as? LocalizedError)?.errorDescription ?? "Something went wrong.")
            return
        }
        switch code {
        case "AI_QUOTA_EXCEEDED", "AI_CONCURRENCY_LIMIT":
            self = .quotaExceeded
        case "CAPABILITY_DISABLED":
            self = .capabilityDisabled
        case "NOT_FOUND":
            self = .notFound
        case "FORBIDDEN":
            self = .forbidden("Your Moliboo is not allowed to answer this one.")
        default:
            self = .unavailable(apiError.userFacingMessage)
        }
    }

    /// The failure that matches a non-ready capability state, for the
    /// rare path where an execution is attempted after the capability
    /// changed elsewhere. Only the capability endpoint's own state
    /// produces these — each state maps to itself and nothing else.
    init?(capabilityState: InFeedCapability.State) {
        switch capabilityState {
        case .cloudOptInRequired:
            self = .cloudOptInRequired
        case .noModelAvailable:
            self = .noModelAvailable
        case .gatewayDisabled:
            self = .capabilityDisabled
        case .ready, .notBorn, .unknown:
            return nil
        }
    }

    var message: String {
        switch self {
        case .quotaExceeded:
            return "You have used your Moliboo answers for now. Try again later — the limit resets on its own."
        case .capabilityDisabled:
            return "Your Moliboo cannot answer right now — the assistant capability is not enabled at the moment. Nothing has been generated. Try again later."
        case .cloudOptInRequired:
            return "Your Moliboo needs cloud AI to answer. Turn on cloud AI above, then try again."
        case .noModelAvailable:
            return "No AI model is available for your Moliboo right now. Nothing has been generated — try again later."
        case .emptyAnswer:
            return "Your Moliboo did not return an answer this time. Nothing was generated — try asking again."
        case .forbidden(let text):
            return text
        case .notFound:
            return "This post is not available to you, so your Moliboo cannot see it either."
        case .unavailable(let text):
            return text
        }
    }
}
