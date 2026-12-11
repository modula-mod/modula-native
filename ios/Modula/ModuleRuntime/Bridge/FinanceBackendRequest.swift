import Foundation
import CoreFoundation

/// Closed Finance vocabulary for the one first-party Finance module.
///
/// JavaScript supplies an action and exact-key params only. Swift builds every
/// method, path and body; JS never supplies a URL, header, account, identity,
/// total, invoice number or status. The shapes are the server Finance DTOs
/// under `/v1/me/finance`: integer minor units plus an explicit ISO currency,
/// date-only bookkeeping dates, and the idempotency key in the create body
/// (that is the server contract, not an `Idempotency-Key` header).
/// Bridge validation is defence in depth — GreenField remains the authority
/// for ownership, totals, transitions and provider settlement.
enum FinanceBridge {
    static let moduleID = "digital.modula.finance"
    /// Debug-only, zero-grant look at the bundled screens. The host, not
    /// JavaScript, decides whether this path may open (see
    /// `ModuleRuntimeController.prepare`); it is never an installation.
    static let previewPath = "/preview"

    /// Backend actions. Host actions (biometrics, device preferences, the
    /// quiet confirmation haptic) are dispatched by `ModulaBridge` itself.
    static let backendActions: Set<String> = [
        "finance.overview", "finance.activity.list",
        "finance.creator.get", "finance.creator.entries",
        "finance.settings.get", "finance.settings.update",
        "finance.entries.create", "finance.entries.get",
        "finance.entries.update", "finance.entries.delete",
        "finance.invoices.list", "finance.invoices.get",
        "finance.invoices.create", "finance.invoices.update",
        "finance.invoices.delete", "finance.invoices.markSent",
        "finance.invoices.void", "finance.invoices.recordPayment",
        "finance.invoices.voidPayment", "finance.invoices.share",
        "finance.invoices.shareRevoke",
    ]
    static let hostActions: Set<String> = [
        "finance.biometric.confirm", "finance.preferences.get",
        "finance.preferences.update", "haptics.confirmation",
    ]
    static var actions: Set<String> { backendActions.union(hostActions) }

    /// Capabilities no other module may ever be granted, however its manifest
    /// is written. Enforced in `ModulePolicy.grant` and again in the bridge.
    static func isScoped(_ capability: String) -> Bool {
        capability.hasPrefix("finance.") || capability == "haptics.confirmation"
    }

    /// Registry permission a verified installation must carry for an action.
    /// Device preferences, biometrics and haptics touch no account data, so
    /// they need no registry grant beyond the manifest declaration.
    static func registryPermission(for action: String) -> String? {
        switch action {
        case "finance.overview", "finance.creator.get", "finance.creator.entries":
            "finance:earnings:read"
        case "finance.activity.list", "finance.settings.get", "finance.entries.get",
             "finance.invoices.list", "finance.invoices.get":
            "finance:bookkeeping:read"
        case "finance.settings.update", "finance.entries.create", "finance.entries.update",
             "finance.entries.delete", "finance.invoices.create", "finance.invoices.update",
             "finance.invoices.delete", "finance.invoices.markSent", "finance.invoices.void",
             "finance.invoices.recordPayment", "finance.invoices.voidPayment",
             "finance.invoices.share", "finance.invoices.shareRevoke":
            "finance:bookkeeping:write"
        default:
            nil
        }
    }
}

struct FinanceBackendRequest {
    let method: String
    let path: String
    let body: JSONValue?
    /// The share response carries a one-time token URL. The host presents the
    /// system share sheet itself and the token never reaches JavaScript.
    var presentsShareSheet = false

    private static let base = "/v1/me/finance"
    private static let queryValueAllowed: CharacterSet = {
        var set = CharacterSet.alphanumerics
        set.insert(charactersIn: "-._~")
        return set
    }()

    static func parse(action: String, params: [String: Any], moduleID: String) -> Self? {
        guard moduleID == FinanceBridge.moduleID,
              FinanceBridge.backendActions.contains(action) else { return nil }
        let keys = Set(params.keys)
        func exact(_ expected: Set<String>) -> Bool { keys == expected }
        func query(_ path: String, _ items: [(String, String)]) -> String {
            guard !items.isEmpty else { return path }
            let encoded = items.map {
                "\($0.0)=\($0.1.addingPercentEncoding(withAllowedCharacters: Self.queryValueAllowed) ?? "")"
            }.joined(separator: "&")
            return "\(path)?\(encoded)"
        }

        switch action {
        case "finance.overview":
            guard keys.isSubset(of: ["month", "timeZone", "today"]) else { return nil }
            var q = Query(params)
            q.pattern("month", "^[0-9]{4}-(0[1-9]|1[0-2])$")
            q.pattern("timeZone", "^[A-Za-z0-9_+-]{1,40}(/[A-Za-z0-9_+-]{1,40}){0,2}$")
            q.date("today")
            guard q.valid else { return nil }
            return Self(method: "GET", path: query("\(base)/overview", q.items), body: nil)
        case "finance.activity.list":
            guard keys.isSubset(of: ["q", "kind", "currency", "from", "to", "hasReceipt", "limit", "cursor", "timeZone"]) else { return nil }
            var q = Query(params)
            q.searchText("q")
            q.choice("kind", ["all", "income", "expense", "invoices", "creator", "receipts"])
            q.currency("currency")
            q.date("from"); q.date("to")
            q.flag("hasReceipt")
            q.integer("limit", 1...100)
            q.cursor()
            q.pattern("timeZone", "^[A-Za-z0-9_+-]{1,40}(/[A-Za-z0-9_+-]{1,40}){0,2}$")
            guard q.valid else { return nil }
            return Self(method: "GET", path: query("\(base)/activity", q.items), body: nil)
        case "finance.creator.get":
            guard exact([]) else { return nil }
            return Self(method: "GET", path: "\(base)/creator", body: nil)
        case "finance.creator.entries":
            guard keys.isSubset(of: ["limit", "cursor"]) else { return nil }
            var q = Query(params)
            q.integer("limit", 1...100); q.cursor()
            guard q.valid else { return nil }
            return Self(method: "GET", path: query("\(base)/creator/entries", q.items), body: nil)
        case "finance.settings.get":
            guard exact([]) else { return nil }
            return Self(method: "GET", path: "\(base)/settings", body: nil)
        case "finance.settings.update":
            guard exact(["defaultCurrency", "businessName", "businessEmail",
                         "businessAddress", "taxId", "invoicePrefix"]),
                  let currency = nullable(params["defaultCurrency"], max: 3, pattern: "^[A-Z]{3}$"),
                  let name = nullable(params["businessName"], max: 120),
                  let email = nullable(params["businessEmail"], max: 200),
                  let address = nullable(params["businessAddress"], max: 500),
                  let taxID = nullable(params["taxId"], max: 60),
                  let prefix = text(params["invoicePrefix"], max: 12, pattern: "^[A-Za-z0-9._/-]{1,12}$")
            else { return nil }
            return Self(method: "PUT", path: "\(base)/settings", body: .object([
                "defaultCurrency": currency, "businessName": name, "businessEmail": email,
                "businessAddress": address, "taxId": taxID, "invoicePrefix": .string(prefix),
            ]))
        case "finance.entries.create":
            guard let body = entryBody(params, create: true) else { return nil }
            return Self(method: "POST", path: "\(base)/entries", body: .object(body))
        case "finance.entries.get":
            guard exact(["entryId"]), let id = identifier(params["entryId"], prefix: "fin_") else { return nil }
            return Self(method: "GET", path: "\(base)/entries/\(id)", body: nil)
        case "finance.entries.update":
            guard let id = identifier(params["entryId"], prefix: "fin_"),
                  var body = entryBody(params, create: false) else { return nil }
            body.removeValue(forKey: "entryId")
            return Self(method: "PATCH", path: "\(base)/entries/\(id)", body: .object(body))
        case "finance.entries.delete":
            guard exact(["entryId", "expectedVersion"]),
                  let id = identifier(params["entryId"], prefix: "fin_"),
                  let version = integer(params["expectedVersion"], 1...9_007_199_254_740_991) else { return nil }
            return Self(method: "DELETE", path: "\(base)/entries/\(id)",
                        body: .object(["expectedVersion": .number(Double(version))]))
        case "finance.invoices.list":
            guard keys.isSubset(of: ["status", "q", "currency", "today", "limit", "cursor"]) else { return nil }
            var q = Query(params)
            q.choice("status", ["draft", "sent", "partially_paid", "overdue", "paid", "void"])
            q.searchText("q"); q.currency("currency"); q.date("today")
            q.integer("limit", 1...100); q.cursor()
            guard q.valid else { return nil }
            return Self(method: "GET", path: query("\(base)/invoices", q.items), body: nil)
        case "finance.invoices.get":
            guard keys.isSubset(of: ["invoiceId", "today"]), keys.contains("invoiceId"),
                  let id = identifier(params["invoiceId"], prefix: "inv_") else { return nil }
            var q = Query(params)
            q.date("today")
            guard q.valid else { return nil }
            return Self(method: "GET", path: query("\(base)/invoices/\(id)", q.items), body: nil)
        case "finance.invoices.create":
            guard let body = invoiceBody(params, create: true) else { return nil }
            return Self(method: "POST", path: "\(base)/invoices", body: .object(body))
        case "finance.invoices.update":
            guard let id = identifier(params["invoiceId"], prefix: "inv_"),
                  var body = invoiceBody(params, create: false) else { return nil }
            body.removeValue(forKey: "invoiceId")
            return Self(method: "PATCH", path: "\(base)/invoices/\(id)", body: .object(body))
        case "finance.invoices.delete", "finance.invoices.markSent", "finance.invoices.void":
            guard exact(["invoiceId", "expectedVersion"]),
                  let id = identifier(params["invoiceId"], prefix: "inv_"),
                  let version = integer(params["expectedVersion"], 1...9_007_199_254_740_991) else { return nil }
            let body = JSONValue.object(["expectedVersion": .number(Double(version))])
            switch action {
            case "finance.invoices.delete":
                return Self(method: "DELETE", path: "\(base)/invoices/\(id)", body: body)
            case "finance.invoices.markSent":
                // Server route is /send, but nothing is emailed: the person
                // issued the invoice and shares it themselves.
                return Self(method: "POST", path: "\(base)/invoices/\(id)/send", body: body)
            default:
                return Self(method: "POST", path: "\(base)/invoices/\(id)/void", body: body)
            }
        case "finance.invoices.recordPayment":
            guard exact(["invoiceId", "idempotencyKey", "amountMinor", "paidOn", "method", "reference"]),
                  let id = identifier(params["invoiceId"], prefix: "inv_"),
                  let key = idempotencyKey(params["idempotencyKey"]),
                  let amount = integer(params["amountMinor"], 1...100_000_000),
                  let paidOn = dateOnly(params["paidOn"]),
                  let method = text(params["method"], max: 20),
                  ["bank_transfer", "cash", "card", "other"].contains(method),
                  let reference = nullable(params["reference"], max: 120) else { return nil }
            return Self(method: "POST", path: "\(base)/invoices/\(id)/payments", body: .object([
                "idempotencyKey": .string(key), "amountMinor": .number(Double(amount)),
                "paidOn": .string(paidOn), "method": .string(method), "reference": reference,
            ]))
        case "finance.invoices.voidPayment":
            guard exact(["invoiceId", "paymentId"]),
                  let id = identifier(params["invoiceId"], prefix: "inv_"),
                  let payment = identifier(params["paymentId"], prefix: "inp_") else { return nil }
            return Self(method: "POST", path: "\(base)/invoices/\(id)/payments/\(payment)/void", body: nil)
        case "finance.invoices.share":
            guard keys.isSubset(of: ["invoiceId", "expiresInDays"]), keys.contains("invoiceId"),
                  let id = identifier(params["invoiceId"], prefix: "inv_") else { return nil }
            var body: [String: JSONValue] = [:]
            if let raw = params["expiresInDays"] {
                guard let days = integer(raw, 1...90) else { return nil }
                body["expiresInDays"] = .number(Double(days))
            }
            return Self(method: "POST", path: "\(base)/invoices/\(id)/share",
                        body: .object(body), presentsShareSheet: true)
        case "finance.invoices.shareRevoke":
            guard exact(["invoiceId"]), let id = identifier(params["invoiceId"], prefix: "inv_") else { return nil }
            return Self(method: "DELETE", path: "\(base)/invoices/\(id)/share", body: nil)
        default:
            return nil
        }
    }

    // MARK: - Bodies

    private static func entryBody(_ params: [String: Any], create: Bool) -> [String: JSONValue]? {
        var expected: Set<String> = ["kind", "amountMinor", "currency", "occurredOn", "title",
                                     "counterparty", "category", "note", "receiptAttachmentId"]
        if create { expected.insert("idempotencyKey") } else { expected.formUnion(["entryId", "expectedVersion"]) }
        guard Set(params.keys) == expected,
              let kind = text(params["kind"], max: 10), ["income", "expense"].contains(kind),
              let amount = integer(params["amountMinor"], 1...100_000_000),
              let currency = text(params["currency"], max: 3, pattern: "^[A-Z]{3}$"),
              let occurredOn = dateOnly(params["occurredOn"]),
              let title = text(params["title"], max: 120, minimum: 1),
              let counterparty = nullable(params["counterparty"], max: 120),
              let category = nullable(params["category"], max: 40),
              let note = nullable(params["note"], max: 500),
              let receipt = nullableID(params["receiptAttachmentId"]) else { return nil }
        var body: [String: JSONValue] = [
            "kind": .string(kind), "amountMinor": .number(Double(amount)),
            "currency": .string(currency), "occurredOn": .string(occurredOn),
            "title": .string(title), "counterparty": counterparty, "category": category,
            "note": note, "receiptAttachmentId": receipt,
        ]
        if create {
            guard let key = idempotencyKey(params["idempotencyKey"]) else { return nil }
            body["idempotencyKey"] = .string(key)
        } else {
            guard let version = integer(params["expectedVersion"], 1...9_007_199_254_740_991) else { return nil }
            body["expectedVersion"] = .number(Double(version))
        }
        return body
    }

    private static func invoiceBody(_ params: [String: Any], create: Bool) -> [String: JSONValue]? {
        var expected: Set<String> = ["currency", "clientName", "clientEmail", "clientAddress",
                                     "issueDate", "dueDate", "taxRateBps", "discountMinor",
                                     "notes", "internalNote", "lines"]
        if create { expected.insert("idempotencyKey") } else { expected.formUnion(["invoiceId", "expectedVersion"]) }
        guard Set(params.keys) == expected,
              let currency = text(params["currency"], max: 3, pattern: "^[A-Z]{3}$"),
              let client = text(params["clientName"], max: 120, minimum: 1),
              let email = nullable(params["clientEmail"], max: 200),
              let address = nullable(params["clientAddress"], max: 500),
              let issue = nullableDate(params["issueDate"]),
              let due = nullableDate(params["dueDate"]),
              let tax = integer(params["taxRateBps"], 0...10_000),
              let discount = integer(params["discountMinor"], 0...5_000_000_000),
              let notes = nullable(params["notes"], max: 1_000),
              let internalNote = nullable(params["internalNote"], max: 500),
              let rawLines = params["lines"] as? [Any], rawLines.count <= 50 else { return nil }
        var lines: [JSONValue] = []
        for raw in rawLines {
            guard let line = raw as? [String: Any],
                  Set(line.keys) == ["description", "quantityThousandths", "unitPriceMinor"],
                  let description = text(line["description"], max: 300, minimum: 1),
                  let quantity = integer(line["quantityThousandths"], 1...1_000_000),
                  let price = integer(line["unitPriceMinor"], 0...100_000_000) else { return nil }
            lines.append(.object([
                "description": .string(description),
                "quantityThousandths": .number(Double(quantity)),
                "unitPriceMinor": .number(Double(price)),
            ]))
        }
        var body: [String: JSONValue] = [
            "currency": .string(currency), "clientName": .string(client),
            "clientEmail": email, "clientAddress": address, "issueDate": issue, "dueDate": due,
            "taxRateBps": .number(Double(tax)), "discountMinor": .number(Double(discount)),
            "notes": notes, "internalNote": internalNote, "lines": .array(lines),
        ]
        if create {
            guard let key = idempotencyKey(params["idempotencyKey"]) else { return nil }
            body["idempotencyKey"] = .string(key)
        } else {
            guard let version = integer(params["expectedVersion"], 1...9_007_199_254_740_991) else { return nil }
            body["expectedVersion"] = .number(Double(version))
        }
        return body
    }

    // MARK: - Scalars. Floats, booleans-as-numbers and oversized strings never pass.

    static func integer(_ value: Any?, _ range: ClosedRange<Int>) -> Int? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              number.doubleValue.rounded() == number.doubleValue,
              number.doubleValue >= Double(range.lowerBound),
              number.doubleValue <= Double(range.upperBound) else { return nil }
        return Int(number.doubleValue)
    }
    static func boolean(_ value: Any?) -> Bool? {
        guard let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() else { return nil }
        return number.boolValue
    }
    private static func text(_ value: Any?, max: Int, minimum: Int = 0, pattern: String? = nil) -> String? {
        guard let string = value as? String, string.count >= minimum, string.count <= max,
              !string.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) && $0 != "\n" })
        else { return nil }
        if let pattern, string.range(of: pattern, options: .regularExpression) == nil { return nil }
        return string
    }
    /// nil return = invalid; `.null` = the person cleared the field.
    private static func nullable(_ value: Any?, max: Int, pattern: String? = nil) -> JSONValue? {
        if value is NSNull { return .null }
        return text(value, max: max, pattern: pattern).map(JSONValue.string)
    }
    private static func nullableID(_ value: Any?) -> JSONValue? {
        if value is NSNull { return .null }
        guard let string = value as? String, ModulaBridge.validID(string) else { return nil }
        return .string(string)
    }
    private static func dateOnly(_ value: Any?) -> String? {
        text(value, max: 10, pattern: "^[0-9]{4}-(0[1-9]|1[0-2])-(0[1-9]|[12][0-9]|3[01])$")
    }
    private static func nullableDate(_ value: Any?) -> JSONValue? {
        if value is NSNull { return .null }
        return dateOnly(value).map(JSONValue.string)
    }
    private static func identifier(_ value: Any?, prefix: String) -> String? {
        guard let string = value as? String, string.hasPrefix(prefix),
              ModulaBridge.validID(string) else { return nil }
        return string
    }
    private static func idempotencyKey(_ value: Any?) -> String? {
        guard let string = value as? String, GreenfieldClient.isSafeIdempotencyKey(string) else { return nil }
        return string
    }

    /// Optional query params, each validated; one bad value invalidates the request.
    private struct Query {
        let params: [String: Any]
        var items: [(String, String)] = []
        var valid = true
        init(_ params: [String: Any]) { self.params = params }

        mutating func pattern(_ key: String, _ regex: String) {
            guard let raw = params[key] else { return }
            guard let value = FinanceBackendRequest.text(raw, max: 512, pattern: regex) else { valid = false; return }
            items.append((key, value))
        }
        mutating func date(_ key: String) {
            guard let raw = params[key] else { return }
            guard let value = FinanceBackendRequest.dateOnly(raw) else { valid = false; return }
            items.append((key, value))
        }
        mutating func currency(_ key: String) { pattern(key, "^[A-Z]{3}$") }
        mutating func choice(_ key: String, _ allowed: [String]) {
            guard let raw = params[key] else { return }
            guard let value = raw as? String, allowed.contains(value) else { valid = false; return }
            items.append((key, value))
        }
        mutating func searchText(_ key: String) {
            guard let raw = params[key] else { return }
            guard let value = raw as? String else { valid = false; return }
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.count <= 200,
                  !trimmed.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
            else { valid = false; return }
            if !trimmed.isEmpty { items.append((key, trimmed)) }
        }
        mutating func flag(_ key: String) {
            guard let raw = params[key] else { return }
            guard let value = FinanceBackendRequest.boolean(raw) else { valid = false; return }
            items.append((key, value ? "true" : "false"))
        }
        mutating func integer(_ key: String, _ range: ClosedRange<Int>) {
            guard let raw = params[key] else { return }
            guard let value = FinanceBackendRequest.integer(raw, range) else { valid = false; return }
            items.append((key, String(value)))
        }
        mutating func cursor() {
            // Server cursor is base64url JSON; nothing else may ride the query.
            pattern("cursor", "^[A-Za-z0-9_-]{1,512}$")
        }
    }
}

/// Device-only Finance preferences (hide amounts, Face ID for Finance),
/// account-scoped so one identity never inherits another's lock. Booleans
/// only — no money, names or documents are stored on the device.
enum FinanceDevicePreferences {
    static func read(accountID: String, defaults: UserDefaults = .standard) -> [String: Any] {
        let stored = defaults.dictionary(forKey: key(accountID)) ?? [:]
        return ["hideAmounts": stored["hideAmounts"] as? Bool ?? false,
                "requireBiometrics": stored["requireBiometrics"] as? Bool ?? false]
    }
    static func write(_ params: [String: Any], accountID: String,
                      defaults: UserDefaults = .standard) -> [String: Any]? {
        guard Set(params.keys) == ["hideAmounts", "requireBiometrics"],
              let hide = FinanceBackendRequest.boolean(params["hideAmounts"]),
              let biometrics = FinanceBackendRequest.boolean(params["requireBiometrics"]) else { return nil }
        defaults.set(["hideAmounts": hide, "requireBiometrics": biometrics], forKey: key(accountID))
        return ["hideAmounts": hide, "requireBiometrics": biometrics]
    }
    private static func key(_ accountID: String) -> String {
        "finance.devicePreferences.v1.\(accountID)"
    }
}
