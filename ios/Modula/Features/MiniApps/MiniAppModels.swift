import Foundation

/// Mini Apps + Bots (P18) — client models.
///
/// Contract: server `services/greenfield-api/src/app/register-miniapps-routes.ts`
/// and `src/domains/miniapps/manifest.ts` (design sections 3, 4, 5, 7).
///
/// Standing rule, honoured on the client exactly as on the server: a Mini
/// App is a signed, hash-pinned Forge package (or, in the declarative
/// tier, pure data rendered by native components). Nothing here downloads
/// or executes JavaScript — there is no web view, no remote bundle, no
/// URL entry point anywhere in this feature. A manifest that declares
/// remote content is refused by `MiniAppManifest.parse` before it can be
/// rendered, mirroring the server validator.

struct MiniAppItem: Identifiable, Hashable, Sendable {
    let id: String
    let version: String
    let kind: String
    let title: String
    let appDescription: String
    let category: String
    let status: String
    let surfaces: [String]
    let packageHash: String?
    let signed: Bool
    let installCount: Int
    let publisherAccountId: String
    let publisherName: String?
    let ownerBotId: String?

    /// Publisher identity shown on catalogue rows, cards and host chrome
    /// (design sections 6.1 and 7.1): the server-provided publisher name
    /// when it sends one, otherwise the publisher account id from the DTO.
    var publisherDisplay: String {
        if let publisherName, !publisherName.isEmpty { return publisherName }
        return publisherAccountId.isEmpty ? "Unknown publisher" : publisherAccountId
    }
    let permissionsSummary: [String]
    let manifest: MiniAppManifest?

    static func decode(from value: JSONValue) -> MiniAppItem? {
        guard let id = value["id"]?.string, let title = value["title"]?.string else { return nil }
        return MiniAppItem(
            id: id,
            version: value["version"]?.string ?? "",
            kind: value["kind"]?.string ?? "rn",
            title: title,
            appDescription: value["description"]?.string ?? "",
            category: value["category"]?.string ?? "utilities",
            status: value["status"]?.string ?? "draft",
            surfaces: value["surfaces"]?.array?.compactMap(\.string) ?? [],
            packageHash: value["packageHash"]?.string,
            signed: value["signed"]?.bool ?? false,
            installCount: value["installCount"]?.int ?? 0,
            publisherAccountId: value["publisherAccountId"]?.string ?? "",
            publisherName: value["publisherName"]?.string ?? value["publisherDisplayName"]?.string,
            ownerBotId: value["ownerBotId"]?.string,
            permissionsSummary: value["permissionsSummary"]?.array?.compactMap(\.string) ?? [],
            manifest: value["manifest"].flatMap { MiniAppManifest.parse(from: $0) }
        )
    }
}

/// The manifest is the entire runtime contract (design section 5.1):
/// anything not declared is denied, on the client as on the server.
struct MiniAppManifest: Hashable, Sendable {
    let id: String
    let version: String
    let kind: String
    let minHostVersion: String
    let bridgeVersion: String?
    let entry: String?
    let surfaces: [String]
    let identityFields: [String]
    let storageQuotaKb: Int
    let networkAllowlist: [String]
    let messagingSendToCurrentChat: Bool
    let payments: Bool
    let location: Bool
    let camera: Bool
    let contacts: Bool
    let notifications: Bool
    let outboundSchema: [String: [String: String]]
    let declarativeScreens: [DeclarativeScreen]

    /// Keys that would make a Mini App downloaded executable content.
    /// Their presence refuses the manifest outright (design section 2.2).
    private static let forbiddenContentKeys: Set<String> = [
        "url", "weburl", "web_url", "html", "htmlurl", "html_url", "scripturl", "script_url",
        "remoteurl", "remote_url", "bundleurl", "bundle_url", "codeurl", "code_url",
        "webappurl", "web_app_url", "entryurl", "entry_url", "homepage", "src",
    ]

    static func parse(from value: JSONValue) -> MiniAppManifest? {
        guard case .object(let raw) = value else { return nil }
        for key in raw.keys where forbiddenContentKeys.contains(key.lowercased()) { return nil }
        guard let id = raw["id"]?.string, let version = raw["version"]?.string else { return nil }
        // Only the design's known kinds exist (sections 5.1 and 12): "rn" and
        // "declarative". Any other kind is refused here, fail closed (B3) —
        // the host must never guess a runtime for an unknown kind.
        let kind = raw["kind"]?.string ?? "rn"
        guard kind == "rn" || kind == "declarative" else { return nil }
        // min_host_version is part of the contract (section 5.3): it must be
        // present and a valid semantic version, or the manifest is refused.
        guard let minHostVersion = (raw["min_host_version"] ?? raw["minHostVersion"])?.string,
              SemanticVersion(minHostVersion) != nil else { return nil }
        // The bridge version the app was built against (section 5.3), when
        // declared: it must be a valid semantic version or the manifest is
        // refused; the host compares it in hostCompatibilityRefusal.
        var bridgeVersion: String? = nil
        if let rawBridge = (raw["bridge_version"] ?? raw["bridgeVersion"] ?? raw["min_bridge_version"] ?? raw["minBridgeVersion"])?.string {
            guard SemanticVersion(rawBridge) != nil else { return nil }
            bridgeVersion = rawBridge
        }
        var entry: String? = nil
        if kind == "rn" {
            guard let rawEntry = raw["entry"]?.string,
                  !rawEntry.contains("://"), !rawEntry.hasPrefix("/"),
                  !rawEntry.hasPrefix("data:"), rawEntry.hasSuffix(".js")
            else { return nil }
            entry = rawEntry
        } else if raw["entry"] != nil {
            return nil
        }
        let caps = raw["capabilities"]
        let allowlist = caps?["network"]?["allowlist"]?.array?.compactMap(\.string) ?? []
        if allowlist.contains(where: { $0.contains("*") || !$0.hasPrefix("https://") }) { return nil }
        let identity = caps?["identity"]?.array?.compactMap(\.string) ?? []
        if identity.contains(where: { $0 != "display_name" && $0 != "avatar" }) { return nil }
        var outbound: [String: [String: String]] = [:]
        if case .object(let schemas) = raw["data_schema"]?["outbound"] ?? .null {
            for (name, schema) in schemas {
                guard case .object(let fields) = schema else { return nil }
                var parsedFields: [String: String] = [:]
                for (field, type) in fields {
                    guard let type = type.string, type == "number" || type == "string" || type == "boolean" else { return nil }
                    parsedFields[field] = type
                }
                outbound[name] = parsedFields
            }
        }
        var screens: [DeclarativeScreen] = []
        if kind == "declarative" {
            // Fail closed (section 12): the schema must be version 1 with at
            // least one screen, and every screen and field must parse — a
            // malformed screen refuses the whole manifest instead of being
            // silently dropped by a compactMap.
            guard case .object(let declarative) = raw["declarative"] ?? .null,
                  declarative["version"]?.int == 1,
                  case .array(let rawScreens) = declarative["screens"] ?? .null,
                  !rawScreens.isEmpty else { return nil }
            for rawScreen in rawScreens {
                guard let screen = DeclarativeScreen.parse(from: rawScreen) else { return nil }
                screens.append(screen)
            }
        } else if raw["declarative"] != nil {
            return nil
        }
        return MiniAppManifest(
            id: id, version: version, kind: kind, minHostVersion: minHostVersion, bridgeVersion: bridgeVersion, entry: entry,
            surfaces: raw["surfaces"]?.array?.compactMap(\.string) ?? [],
            identityFields: identity,
            storageQuotaKb: caps?["storage"]?["quota_kb"]?.int ?? 0,
            networkAllowlist: allowlist,
            messagingSendToCurrentChat: caps?["messaging"]?["send_to_current_chat"]?.bool ?? false,
            payments: caps?["payments"]?.bool ?? false,
            location: caps?["location"]?.bool ?? false,
            camera: caps?["camera"]?.bool ?? false,
            contacts: caps?["contacts"]?.bool ?? false,
            notifications: caps?["notifications"]?.bool ?? false,
            outboundSchema: outbound,
            declarativeScreens: screens
        )
    }

    /// Bridge methods the host may expose to this app (design section 5.2).
    /// A method not listed, or whose capability is undeclared, is refused.
    func bridgeMethodAllowed(_ method: String) -> Bool {
        switch method {
        case "ready", "close", "getTheme", "haptic": return true
        case "getUser": return identityFields.contains("display_name")
        case "fetch": return !networkAllowlist.isEmpty
        case "storageGet", "storageSet": return storageQuotaKb > 0
        case "sendData": return messagingSendToCurrentChat
        case "openInvoice": return payments
        case "requestLocation": return location
        case "requestCamera": return camera
        case "requestContacts": return contacts
        default: return false
        }
    }

    /// Section 5.3 / 6.3 refusal: non-nil when this app requires a newer
    /// host or bridge than this client provides. The host refuses to launch
    /// in that case; the store also refuses to install.
    var hostCompatibilityRefusal: String? {
        if let required = SemanticVersion(minHostVersion), let host = SemanticVersion(ModulaHost.version), required > host {
            return "This Mini App needs Modula host version \(minHostVersion), but this app provides \(ModulaHost.version). Please update Modula."
        }
        if let bridgeVersion, let required = SemanticVersion(bridgeVersion), let bridge = SemanticVersion(ModuleRuntimeController.bridgeVersion), required > bridge {
            return "This Mini App needs bridge version \(bridgeVersion), but this app provides \(ModuleRuntimeController.bridgeVersion). Please update Modula."
        }
        return nil
    }

    /// Validate sendData against the declared outbound schema, mirroring
    /// the server check: undeclared payloads, fields or wrong types fail.
    func validateSendData(payloadName: String, data: [String: JSONValue]) -> Bool {
        guard let schema = outboundSchema[payloadName] else { return false }
        for (key, value) in data {
            guard let expected = schema[key] else { return false }
            switch (expected, value) {
            case ("number", .number), ("string", .string), ("boolean", .bool): continue
            default: return false
            }
        }
        return Set(schema.keys) == Set(data.keys)
    }
}

/// One screen of a declarative Mini App (design section 12): UI declared
/// as data, rendered by native components, logic on the builder's server
/// through the Bot API. No client code exists to execute.
struct DeclarativeScreen: Identifiable, Hashable, Sendable {
    let id: String
    let type: String
    let title: String
    let fields: [DeclarativeField]
    let itemsSource: String?
    let options: [String]
    let submitAction: String?

    static func parse(from value: JSONValue) -> DeclarativeScreen? {
        guard let id = value["id"]?.string, let type = value["type"]?.string,
              let title = value["title"]?.string else { return nil }
        // Only the in-scope screen types exist (section 12): form, list and
        // choice. An unknown type refuses the screen — and, through the
        // manifest parser, the whole manifest.
        guard type == "form" || type == "list" || type == "choice" else { return nil }
        var fields: [DeclarativeField] = []
        if type == "form" {
            guard case .array(let rawFields) = value["fields"] ?? .null, !rawFields.isEmpty else { return nil }
            for field in rawFields {
                guard let name = field["name"]?.string, let fieldType = field["type"]?.string,
                      let label = field["label"]?.string else { return nil }
                guard fieldType == "text" || fieldType == "number" || fieldType == "date" || fieldType == "select" || fieldType == "textarea" else { return nil }
                let options = field["options"]?.array?.compactMap(\.string) ?? []
                if fieldType == "select", options.isEmpty { return nil }
                fields.append(DeclarativeField(
                    name: name, type: fieldType, label: label,
                    required: field["required"]?.bool ?? false,
                    options: options
                ))
            }
        }
        if type == "list" {
            guard let source = value["itemsSource"]?.string, !source.isEmpty else { return nil }
            _ = source
        }
        let options = value["options"]?.array?.compactMap(\.string) ?? []
        if type == "choice", options.isEmpty { return nil }
        return DeclarativeScreen(
            id: id, type: type, title: title, fields: fields,
            itemsSource: value["itemsSource"]?.string,
            options: options,
            submitAction: value["submitAction"]?.string
        )
    }
}

struct DeclarativeField: Hashable, Sendable {
    let name: String
    let type: String
    let label: String
    let required: Bool
    let options: [String]
}

/// A bot's public profile (design section 4.3): rendered natively, always
/// with its bot badge and publisher-visible identity.
struct BotProfile: Identifiable, Hashable, Sendable {
    let botId: String
    let handle: String
    let displayName: String
    let botDescription: String
    let commands: [BotCommand]
    let linkedMiniAppIds: [String]
    let status: String
    let publisherAccountId: String
    let publisherName: String?
    let reviewStatus: String

    /// Publisher identity for the profile (section 4.3: no bot is shown
    /// without its publisher). The server bot DTO does not currently send a
    /// publisher field, so this decodes publisherAccountId / ownerAccountId /
    /// publisherId when present and otherwise says so plainly in the UI.
    var publisherDisplay: String {
        if let publisherName, !publisherName.isEmpty { return publisherName }
        return publisherAccountId.isEmpty ? "Not provided by the server" : publisherAccountId
    }

    var id: String { botId }

    static func decode(from value: JSONValue) -> BotProfile? {
        guard let botId = value["botId"]?.string, let handle = value["handle"]?.string else { return nil }
        let commands = value["commands"]?.array?.compactMap { entry -> BotCommand? in
            guard let command = entry["command"]?.string, let description = entry["description"]?.string else { return nil }
            return BotCommand(command: command, description: description)
        } ?? []
        return BotProfile(
            botId: botId, handle: handle,
            displayName: value["displayName"]?.string ?? handle,
            botDescription: value["description"]?.string ?? "",
            commands: commands,
            linkedMiniAppIds: value["linkedMiniAppIds"]?.array?.compactMap(\.string) ?? [],
            status: value["status"]?.string ?? "active",
            publisherAccountId: value["publisherAccountId"]?.string ?? value["ownerAccountId"]?.string ?? value["publisherId"]?.string ?? "",
            publisherName: value["publisherName"]?.string ?? value["publisherDisplayName"]?.string,
            reviewStatus: value["reviewStatus"]?.string ?? value["status"]?.string ?? "active"
        )
    }
}

struct BotCommand: Hashable, Sendable {
    let command: String
    let description: String
}

/// A native inline keyboard (design section 4.3): structured data the bot
/// sent; Modula renders the buttons, a tap sends a callback to the bot.
struct InlineKeyboard: Hashable, Sendable {
    let rows: [[InlineKeyboardButton]]

    static func decode(from value: JSONValue) -> InlineKeyboard? {
        guard case .array(let rows) = value else { return nil }
        let parsedRows = rows.compactMap { row -> [InlineKeyboardButton]? in
            guard case .array(let buttons) = row else { return nil }
            return buttons.compactMap { button -> InlineKeyboardButton? in
                guard let text = button["text"]?.string else { return nil }
                return InlineKeyboardButton(
                    text: text,
                    callbackData: button["callbackData"]?.string,
                    url: button["url"]?.string,
                    miniAppId: button["miniAppId"]?.string
                )
            }
        }
        return InlineKeyboard(rows: parsedRows)
    }
}

struct InlineKeyboardButton: Hashable, Sendable {
    let text: String
    let callbackData: String?
    let url: String?
    let miniAppId: String?
}

/// Deep link carried by Mini App cards in chat and feed (design 7.2):
/// `modula://miniapp/<registry-id>?context=<chat-id|post-id>&payload=<opaque>`.
/// A card is inert until tapped; nothing executes on receipt.
struct MiniAppDeepLink: Hashable, Sendable {
    let miniAppId: String
    let context: String?
    let payload: String?

    static func parse(_ body: String) -> MiniAppDeepLink? {
        let prefix = "modula://miniapp/"
        guard body.hasPrefix(prefix) else { return nil }
        // Find 253a B2 neighbour: the prefix test already keeps a hidden
        // link from becoming a card; a hidden context or payload in an
        // otherwise visible link must not ride into the card either, so
        // such a body stays ordinary (redacted) text.
        guard ModulaMarkup.hiddenContentRanges(in: body).isEmpty else { return nil }
        let rest = String(body.dropFirst(prefix.count))
        let parts = rest.split(separator: "?", maxSplits: 1)
        guard let idPart = parts.first, !idPart.isEmpty else { return nil }
        var context: String? = nil
        var payload: String? = nil
        if parts.count > 1 {
            for pair in parts[1].split(separator: "&") {
                let kv = pair.split(separator: "=", maxSplits: 1)
                guard kv.count == 2 else { continue }
                if kv[0] == "context" { context = String(kv[1]) }
                if kv[0] == "payload" { payload = String(kv[1]) }
            }
        }
        return MiniAppDeepLink(miniAppId: String(idPart), context: context, payload: payload)
    }
}

/// The result of the server launch check (design section 6.1): the host
/// launches only when the server allows it AND the pinned hash matches
/// what was recorded at install time.
struct MiniAppLaunchGrant: Sendable {
    let miniAppId: String
    let version: String
    let kind: String
    let packageHash: String?
    let manifest: MiniAppManifest?
    /// Signed state carried by the grant itself (B2): decoded from the
    /// grant's signed flag when the server sends one, otherwise from the
    /// presence of its signature key id. The host must read this, never the
    /// possibly stale catalogue item.
    let signed: Bool
    let signatureKeyId: String?
    let publisherAccountId: String

    static func decode(from value: JSONValue) -> MiniAppLaunchGrant? {
        guard value["allowed"]?.bool == true, let id = value["miniAppId"]?.string else { return nil }
        return MiniAppLaunchGrant(
            miniAppId: id,
            version: value["version"]?.string ?? "",
            kind: value["kind"]?.string ?? "rn",
            packageHash: value["packageHash"]?.string,
            manifest: value["manifest"].flatMap { MiniAppManifest.parse(from: $0) },
            signed: value["signed"]?.bool ?? (value["signatureKeyId"]?.string != nil),
            signatureKeyId: value["signatureKeyId"]?.string,
            publisherAccountId: value["publisherAccountId"]?.string ?? ""
        )
    }
}
