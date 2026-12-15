import Foundation

/// Governed `function.invoke` frontend action contract v1 — the native
/// half of `~/workspace/function-invoke-1214/CONTRACT.md` (server PR #499).
///
/// The server validator rejects a new package whose `function.invoke`
/// action is not exactly this shape, but it does not re-validate stored
/// frontends when serving them, so an already-installed package can still
/// carry a legacy flat action. This host therefore re-validates the whole
/// contract on device, fail-closed, per action: an action that parses here
/// is the only kind that can ever call the governed endpoint, and every
/// other `function.invoke` button renders disabled — visible honesty,
/// never a guessed call, never an error button, and never a reason to
/// refuse the rest of the frontend.
///
/// Nothing here invents a default the contract does not define. The input
/// object is built only from the declared bindings, `onSuccess` is one
/// bounded outcome applied only to a `completed` response, and a
/// `dispatched` (host-executor) response is a failure in v1: no polling,
/// no success navigation, no fallback to a record write or another version.
struct ProductUIFunctionInvoke: Equatable, Sendable {
    enum InputSource: Equatable, Sendable {
        /// The declared field definition travels with the binding so the
        /// draft string is typed the way the field itself declares
        /// (a rich-text document stays a document, a number a number).
        case formField(fieldId: String, field: JSONValue)
        case recordId
        case routeParam(name: String)
        case literal(JSONValue)
        case idempotencyKey
        case localDate

        /// The three sources that can be absent at runtime; the only ones
        /// a binding may mark `required: false`.
        var canBeAbsent: Bool {
            switch self {
            case .formField, .recordId, .routeParam: true
            case .literal, .idempotencyKey, .localDate: false
            }
        }
    }

    struct InputBinding: Equatable, Sendable {
        let target: String
        let required: Bool
        let source: InputSource
    }

    enum RouteParamSource: Equatable, Sendable {
        case outputField(String)
        case recordId
        case routeParam(String)
    }

    struct RouteParam: Equatable, Sendable {
        let name: String
        let source: RouteParamSource
    }

    enum OnSuccess: Equatable, Sendable {
        case refresh(message: String?)
        case stay(message: String?)
        case dismiss(message: String?)
        case routeOpen(route: String, routeParams: [RouteParam], message: String?)

        var message: String? {
            switch self {
            case .refresh(let message), .stay(let message), .dismiss(let message):
                message
            case .routeOpen(_, _, let message):
                message
            }
        }
    }

    let functionId: String
    let functionVersion: String
    let inputBindings: [InputBinding]
    let onSuccess: OnSuccess
}

/// One user attempt, frozen at the tap: the assembled input and the single
/// mutation id that is both the body's `mutationId` and the value of any
/// `idempotencyKey` input binding. A transport retry inside the client
/// (the one 401-refresh retry) re-sends this exact body; a new tap builds
/// a new request with a new id. The record and route parameters the action
/// was invoked with travel too, so a success route resolves against the
/// context of the tap, not whatever is on screen when the answer lands.
struct ProductUIFunctionInvokeRequest: Equatable, Sendable {
    let actionId: String
    let invoke: ProductUIFunctionInvoke
    let mutationId: String
    let input: [String: JSONValue]
    let recordId: String?
    let routeParams: [String: String]

    var body: JSONValue {
        .object(["input": .object(input), "mutationId": .string(mutationId)])
    }
}

enum ProductUIFunctionInvokeContract {
    // MARK: - Parsing (the server validator's rules, enforced again)

    /// Every valid v1 `function.invoke` action in the artifact, keyed by
    /// action id. An id declared twice is ambiguous, so it gets no entry;
    /// a legacy or malformed action gets no entry either, which is exactly
    /// what disables its button.
    static func parse(raw: JSONValue, productId: String) -> [String: ProductUIFunctionInvoke] {
        let actions = raw["actions"]?.array ?? []
        let ids = actions.compactMap { $0["id"]?.string }
        let duplicated = Set(ids.filter { id in ids.filter { $0 == id }.count > 1 })
        let fields = declaredFields(raw)
        let routes = (raw["routes"]?.array ?? []).compactMap { $0["path"]?.string }
        let routeParamNames = Set(routes.flatMap { parameterNames(of: $0) })
        var parsed: [String: ProductUIFunctionInvoke] = [:]
        for action in actions {
            guard let id = action["id"]?.string, !duplicated.contains(id),
                  let invoke = parse(action: action, productId: productId, fields: fields,
                                     routes: routes, routeParamNames: routeParamNames)
            else { continue }
            parsed[id] = invoke
        }
        return parsed
    }

    private static func parse(
        action: JSONValue, productId: String, fields: [String: JSONValue],
        routes: [String], routeParamNames: Set<String>
    ) -> ProductUIFunctionInvoke? {
        // Allowed top-level action keys, exhaustively. In particular the
        // legacy flat `functionId`, `input`, `route`, `capability` and
        // friends reject the action: there is one source of truth.
        guard case .object(let keys) = action,
              Set(keys.keys).isSubset(of: ["id", "family", "label", "icon", "confirm", "destructive", "functionInvoke"]),
              let id = keys["id"]?.string, !id.isEmpty,
              keys["family"]?.string == "function.invoke",
              keys["label"] == nil || keys["label"]?.string != nil,
              keys["confirm"] == nil || keys["confirm"]?.bool != nil,
              keys["destructive"] == nil || keys["destructive"]?.bool != nil,
              case .object(let invoke)? = keys["functionInvoke"]
        else { return nil }
        if let icon = keys["icon"] {
            guard let text = icon.string, (1...80).contains(text.utf16.count),
                  !["http:", "https:", "data:", "javascript:"].contains(where: { text.lowercased().contains($0) })
            else { return nil }
        }
        guard Set(invoke.keys) == ["contractVersion", "functionId", "functionVersion", "inputBindings", "onSuccess"],
              invoke["contractVersion"]?.string == "1",
              let functionId = invoke["functionId"]?.string,
              isGovernedFunctionId(functionId, productId: productId),
              let functionVersion = invoke["functionVersion"]?.string,
              matches(functionVersion, #"^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:-[0-9A-Za-z.-]+)?(?:\+[0-9A-Za-z.-]+)?$"#),
              let declared = invoke["inputBindings"]?.array, declared.count <= 24,
              let onSuccess = parseOnSuccess(invoke["onSuccess"], routes: routes, routeParamNames: routeParamNames)
        else { return nil }
        var bindings: [ProductUIFunctionInvoke.InputBinding] = []
        var targets: Set<String> = []
        for entry in declared {
            guard let binding = parseBinding(entry, fields: fields, routeParamNames: routeParamNames),
                  !targets.contains(binding.target)
            else { return nil }
            targets.insert(binding.target)
            bindings.append(binding)
        }
        return ProductUIFunctionInvoke(
            functionId: functionId, functionVersion: functionVersion,
            inputBindings: bindings, onSuccess: onSuccess
        )
    }

    /// A local id, or fully qualified under the artifact's own product id.
    /// A function namespaced under a different product is rejected: v1
    /// invokes only functions the same product's installed release declares.
    static func isGovernedFunctionId(_ value: String, productId: String) -> Bool {
        guard (1...200).contains(value.utf16.count) else { return false }
        if matches(value, "^[a-z][a-z0-9-]*$") { return true }
        let prefix = "\(productId).function."
        guard value.hasPrefix(prefix) else { return false }
        let segments = value.dropFirst(prefix.count).split(separator: ".", omittingEmptySubsequences: false)
        return !segments.isEmpty && segments.allSatisfy { matches(String($0), "^[a-z][a-z0-9-]+$") }
    }

    /// One top-level property: no dots, no brackets, no nesting, and never
    /// a prototype-polluting name. Shared by input targets and output fields.
    static func isPropertyName(_ value: String) -> Bool {
        value != "constructor" && value != "prototype"
            && matches(value, "^[a-zA-Z][a-zA-Z0-9_]{0,63}$")
    }

    private static func parseBinding(
        _ entry: JSONValue, fields: [String: JSONValue], routeParamNames: Set<String>
    ) -> ProductUIFunctionInvoke.InputBinding? {
        guard case .object(let keys) = entry,
              Set(keys.keys).isSubset(of: ["target", "source", "required"]),
              let target = keys["target"]?.string, isPropertyName(target),
              keys["required"] == nil || keys["required"]?.bool != nil,
              case .object(let source)? = keys["source"],
              let kind = source["kind"]?.string
        else { return nil }
        let required = keys["required"]?.bool ?? true
        let parsed: ProductUIFunctionInvoke.InputSource
        switch kind {
        case "formField":
            guard Set(source.keys) == ["kind", "fieldId"],
                  let fieldId = source["fieldId"]?.string,
                  let field = fields[fieldId]
            else { return nil }
            parsed = .formField(fieldId: fieldId, field: field)
        case "recordId":
            guard Set(source.keys) == ["kind"] else { return nil }
            parsed = .recordId
        case "routeParam":
            guard Set(source.keys) == ["kind", "name"],
                  let name = source["name"]?.string, routeParamNames.contains(name)
            else { return nil }
            parsed = .routeParam(name: name)
        case "literal":
            // A scalar only, verbatim. Structured input comes from a form
            // field, never from a literal blob in the package.
            guard Set(source.keys) == ["kind", "value"], let value = source["value"] else { return nil }
            switch value {
            case .string(let text): guard text.utf16.count <= 500 else { return nil }
            case .number(let number): guard number.isFinite else { return nil }
            case .bool, .null: break
            case .object, .array: return nil
            }
            parsed = .literal(value)
        case "idempotencyKey":
            guard Set(source.keys) == ["kind"] else { return nil }
            parsed = .idempotencyKey
        case "localDate":
            guard Set(source.keys) == ["kind"] else { return nil }
            parsed = .localDate
        default:
            return nil
        }
        // `required: false` is only meaningful for a source that can be absent.
        guard required || parsed.canBeAbsent else { return nil }
        return ProductUIFunctionInvoke.InputBinding(target: target, required: required, source: parsed)
    }

    private static func parseOnSuccess(
        _ value: JSONValue?, routes: [String], routeParamNames: Set<String>
    ) -> ProductUIFunctionInvoke.OnSuccess? {
        guard case .object(let keys)? = value, let kind = keys["kind"]?.string else { return nil }
        var message: String?
        if let declared = keys["message"] {
            // A literal, shown verbatim; output is never spliced into it.
            guard let text = declared.string, (1...120).contains(text.utf16.count),
                  text.unicodeScalars.allSatisfy({ $0.value > 0x1F && $0.value != 0x7F })
            else { return nil }
            message = text
        }
        switch kind {
        case "refresh", "stay", "dismiss":
            guard Set(keys.keys).isSubset(of: ["kind", "message"]) else { return nil }
            return kind == "refresh" ? .refresh(message: message)
                : kind == "stay" ? .stay(message: message) : .dismiss(message: message)
        case "route.open":
            guard Set(keys.keys).isSubset(of: ["kind", "route", "routeParams", "message"]),
                  let route = keys["route"]?.string, routes.contains(route),
                  let declared = keys["routeParams"]?.array
            else { return nil }
            let names = parameterNames(of: route)
            // Every parameter once, no extras, no duplicates — and a route
            // that names one parameter twice cannot be covered once.
            guard Set(names).count == names.count, declared.count == names.count else { return nil }
            var params: [ProductUIFunctionInvoke.RouteParam] = []
            for entry in declared {
                guard case .object(let entryKeys) = entry,
                      Set(entryKeys.keys) == ["name", "source"],
                      let name = entryKeys["name"]?.string, names.contains(name),
                      !params.contains(where: { $0.name == name }),
                      case .object(let source)? = entryKeys["source"],
                      let sourceKind = source["kind"]?.string
                else { return nil }
                let parsed: ProductUIFunctionInvoke.RouteParamSource
                switch sourceKind {
                case "outputField":
                    guard Set(source.keys) == ["kind", "field"],
                          let field = source["field"]?.string, isPropertyName(field)
                    else { return nil }
                    parsed = .outputField(field)
                case "recordId":
                    guard Set(source.keys) == ["kind"] else { return nil }
                    parsed = .recordId
                case "routeParam":
                    guard Set(source.keys) == ["kind", "name"],
                          let other = source["name"]?.string, routeParamNames.contains(other)
                    else { return nil }
                    parsed = .routeParam(other)
                default:
                    return nil
                }
                params.append(ProductUIFunctionInvoke.RouteParam(name: name, source: parsed))
            }
            return .routeOpen(route: route, routeParams: params, message: message)
        default:
            return nil
        }
    }

    /// Field ids declared by a `field` component anywhere in the artifact's
    /// views (roots, states and fallbacks included). One id declared with
    /// two different types is ambiguous, so it is dropped rather than typed
    /// by whichever declaration happened to come first.
    private static func declaredFields(_ raw: JSONValue) -> [String: JSONValue] {
        var fields: [String: JSONValue] = [:]
        var ambiguous: Set<String> = []
        func walk(_ node: JSONValue) {
            switch node {
            case .object(let keys):
                if keys["type"]?.string == "field", let field = keys["field"],
                   let id = field["id"]?.string, !id.isEmpty {
                    if let existing = fields[id] {
                        if existing["type"]?.string != field["type"]?.string
                            || existing["recordType"]?.string != field["recordType"]?.string {
                            ambiguous.insert(id)
                        }
                    } else {
                        fields[id] = field
                    }
                }
                keys.values.forEach(walk)
            case .array(let items):
                items.forEach(walk)
            default:
                break
            }
        }
        (raw["views"]?.array ?? []).forEach(walk)
        for id in ambiguous { fields[id] = nil }
        return fields
    }

    static func parameterNames(of route: String) -> [String] {
        route.split(separator: "/").compactMap { segment in
            segment.hasPrefix(":") && segment.count > 1 ? String(segment.dropFirst()) : nil
        }
    }

    /// Anchored patterns must cover the whole string: ICU's `$` also matches
    /// before a trailing newline, which would let `"1.0.0\n"` pass as semver.
    private static func matches(_ value: String, _ pattern: String) -> Bool {
        value.range(of: pattern, options: .regularExpression) == value.startIndex..<value.endIndex
    }

    // MARK: - Input assembly

    struct AssemblyFailure: Error, Equatable {
        let message: String
    }

    /// Builds the input object only from the declared bindings. A source is
    /// absent when it has no value or a zero-length string (a literal `null`
    /// is a declared value, not absent): absent and required means the
    /// server is not called at all, absent and optional means the target is
    /// omitted entirely — never `null`, never `""`, never a default. A
    /// present value that is not what its field declares (a number field
    /// holding text, an unreadable document) also stops the call rather
    /// than being quietly dropped.
    static func assembleInput(
        _ invoke: ProductUIFunctionInvoke, moduleId: String, drafts: [String: String],
        recordId: String?, routeParams: [String: String], mutationId: String, localDate: String
    ) -> Result<[String: JSONValue], AssemblyFailure> {
        var input: [String: JSONValue] = [:]
        for binding in invoke.inputBindings {
            var value: JSONValue?
            switch binding.source {
            case .formField(let fieldId, let field):
                if let draft = drafts[fieldId], !draft.isEmpty {
                    guard let typed = typedFieldValue(draft, field: field, moduleId: moduleId) else {
                        return .failure(AssemblyFailure(
                            message: "Check the \(field["label"]?.string ?? fieldId) field, then try again."))
                    }
                    value = typed
                }
            case .recordId:
                value = recordId.flatMap { $0.isEmpty ? nil : .string($0) }
            case .routeParam(let name):
                value = routeParams[name].flatMap { $0.isEmpty ? nil : .string($0) }
            case .literal(let literal):
                value = literal
            case .idempotencyKey:
                value = .string(mutationId)
            case .localDate:
                value = .string(localDate)
            }
            if let value {
                input[binding.target] = value
            } else if binding.required {
                return .failure(AssemblyFailure(
                    message: "This action needs something this screen does not have yet, so nothing was sent."))
            }
        }
        return .success(input)
    }

    /// The draft string as the value its field declares, mirroring what a
    /// record write sends for the same field — except a plain string goes
    /// verbatim, because the function schema, not this host, decides what
    /// trimming means. Nil is a present-but-unreadable value.
    private static func typedFieldValue(_ draft: String, field: JSONValue, moduleId: String) -> JSONValue? {
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        switch field["type"]?.string ?? "text" {
        case "boolean":
            switch trimmed.lowercased() {
            case "true", "yes", "1": return .bool(true)
            case "false", "no", "0": return .bool(false)
            default: return nil
            }
        case "number":
            guard let number = Double(trimmed), number.isFinite else { return nil }
            return .number(number)
        case "tags":
            return .array(trimmed.split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
                .map { .string($0) })
        case "richText":
            guard let document = try? StructuredDocument.parse(draft),
                  let data = document.serialize().data(using: .utf8),
                  let value = try? JSONDecoder().decode(JSONValue.self, from: data)
            else { return nil }
            return value
        case "json":
            guard let data = trimmed.data(using: .utf8),
                  let value = try? JSONDecoder().decode(JSONValue.self, from: data),
                  case .object = value
            else { return nil }
            return value
        case "recordReference":
            guard !trimmed.isEmpty, let recordType = field["recordType"]?.string else { return nil }
            return .object(["record": .object([
                "moduleId": .string(moduleId),
                "recordType": .string(recordType),
                "recordId": .string(trimmed),
            ])])
        default:
            return .string(draft)
        }
    }

    /// The device's current local calendar date, `YYYY-MM-DD`. Gregorian
    /// and POSIX whatever the device calendar is, so the server never has
    /// to guess which date system a daily note belongs to.
    static func localDate(_ date: Date = Date(), timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }

    // MARK: - Endpoint and response

    /// Path segments percent-encoded individually (a semver build suffix
    /// contains `+`). Nil when the product id is not a module id at all.
    static func path(moduleId: String, invoke: ProductUIFunctionInvoke) -> String? {
        guard GreenfieldClient.modulePath(moduleId) != nil else { return nil }
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        func segment(_ value: String) -> String? {
            value.addingPercentEncoding(withAllowedCharacters: allowed)
        }
        guard let module = segment(moduleId), let function = segment(invoke.functionId),
              let version = segment(invoke.functionVersion)
        else { return nil }
        return "/v1/modules/\(module)/functions/\(function)/\(version)/invoke"
    }

    enum Outcome: Equatable {
        case completed(JSONValue)
        case failed(String)
    }

    /// `onSuccess` applies only to `completed`. A host dispatch is a
    /// failure in v1 — no polling, no success — and so is any other or
    /// missing status, and a completion carrying no output at all.
    static func outcome(of data: JSONValue) -> Outcome {
        switch data["status"]?.string {
        case "completed":
            guard case .object(let keys) = data, let output = keys["output"] else {
                return .failed("This module function answered without a result, so nothing was applied.")
            }
            return .completed(output)
        case "dispatched":
            return .failed("This module function runs on a host executor, which this screen cannot use yet. Nothing was applied.")
        default:
            return .failed("This module function did not complete, so nothing was applied.")
        }
    }

    /// Honest copy for every refusal the endpoint defines. The server is
    /// the authority on installations, releases, permission reviews and
    /// schemas; this only says plainly which gate said no.
    static func failureMessage(for error: APIError) -> String {
        if case .rejected(413, _) = error {
            return "That was too large to send. Shorten it, then try again."
        }
        switch error.code {
        case "FUNCTION_NOT_AVAILABLE":
            return "The installed version of this module does not provide that function."
        case "NOT_FOUND":
            return "This module is not installed on your account."
        case "INSTALLATION_DISABLED":
            return "This module is turned off. Turn it on, then try again."
        case "UNTRUSTED_RELEASE":
            return "The installed version of this module is not trusted to run functions."
        case "PERMISSION_REVIEW_REQUIRED":
            return "Review this module's permissions first, then try again."
        case "MODULE_PERMISSION_DENIED":
            return "This module does not have permission to run that function. Review its permissions, then try again."
        case "CAPABILITY_DISABLED", "CAPABILITY_UNAVAILABLE":
            return "That function is not available right now."
        case "VALIDATION_FAILED":
            return "The module could not accept those details. Check them, then try again."
        case "MUTATION_REUSE_CONFLICT":
            return "That attempt was already used for something else. Try again."
        case "CONFLICT":
            return "That is still running. Give it a moment, then try again."
        case "RATE_LIMITED":
            return "Too many attempts. Try again shortly."
        case "FORBIDDEN":
            return "That function is not allowed for this account."
        default:
            return error.userFacingMessage
        }
    }

    // MARK: - Success navigation

    /// The declared route with every parameter filled from its one declared
    /// source, or nil when any value is missing or not a bounded string or
    /// finite number. Nil means navigation fails closed: the caller shows
    /// an error and does not re-invoke. Values are percent-encoded as one
    /// path segment, so an output id can never grow extra segments.
    static func successPath(
        route: String, params: [ProductUIFunctionInvoke.RouteParam], output: JSONValue,
        recordId: String?, routeParams: [String: String]
    ) -> String? {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        var segments: [String] = []
        for segment in route.split(separator: "/", omittingEmptySubsequences: false) {
            guard segment.hasPrefix(":"), segment.count > 1 else {
                segments.append(String(segment))
                continue
            }
            guard let param = params.first(where: { $0.name == String(segment.dropFirst()) }) else { return nil }
            let raw: JSONValue?
            switch param.source {
            case .outputField(let field): raw = output[field]
            case .recordId: raw = recordId.map { .string($0) }
            case .routeParam(let name): raw = routeParams[name].map { .string($0) }
            }
            let text: String
            if let value = raw?.string, (1...200).contains(value.utf16.count) {
                text = value
            } else if let value = raw?.number, value.isFinite {
                text = plainNumber(value)
            } else {
                return nil
            }
            guard let encoded = text.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
            segments.append(encoded)
        }
        return segments.joined(separator: "/")
    }

    /// A finite number without an exponent, expanded from Swift's shortest
    /// round-trip spelling so `1e+20` and `1.5e-07` keep their exact digits.
    static func plainNumber(_ value: Double) -> String {
        let spelled = String(value)
        guard let marker = spelled.firstIndex(where: { $0 == "e" || $0 == "E" }),
              let exponent = Int(spelled[spelled.index(after: marker)...])
        else { return spelled.hasSuffix(".0") ? String(spelled.dropLast(2)) : spelled }
        var mantissa = String(spelled[..<marker])
        let sign = mantissa.hasPrefix("-") ? "-" : ""
        if !sign.isEmpty { mantissa.removeFirst() }
        let parts = mantissa.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        let digits = parts.joined()
        let point = (parts.first?.count ?? 0) + exponent
        if point <= 0 {
            return sign + "0." + String(repeating: "0", count: -point) + digits
        }
        if point >= digits.count {
            return sign + digits + String(repeating: "0", count: point - digits.count)
        }
        let index = digits.index(digits.startIndex, offsetBy: point)
        return sign + digits[..<index] + "." + digits[index...]
    }
}
