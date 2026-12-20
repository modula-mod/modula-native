import Foundation
import CryptoKit

/// Host-owned parse of `application/vnd.modula.frontend+json`.
/// The bytes are treated as data, never evaluated as JavaScript.
struct ProductUIDocument: Equatable, Sendable {
    static let mediaType = "application/vnd.modula.frontend+json"
    static let schema = "modula.frontend.1.0"
    static let maxBytes = 1_048_576
    static let supportedRuntimes: Set<String> = ["declarative", "product-ui"]
    static let supportedHostVersions = ["0.1.0", "1.0.0", "1.1.0"]

    static let forbiddenKeys: Set<String> = [
        "script", "rawjs", "rawhtml", "html", "jsx", "tsx", "css", "style",
        "remotebundle", "remoteentry", "customcomponentname", "webview",
        "unsafewebview", "networkurl", "eval",
    ]

    static let baselineComponents: Set<String> = [
        "section", "text", "label", "metadata", "badge", "image", "icon", "divider",
        "stack", "row", "grid", "scroll", "recordList", "recordRow", "field", "button",
        "menu", "search", "filter", "sort", "tabs", "picker", "toolbar", "sheet",
        "emptyState", "errorState", "loadingState", "media", "progress",
        "list", "listRow",
    ]

    static let advancedComponents: [String: String] = [
        "richText": "ui.richText@1",
        "richDocumentEditor": "ui.richText@1",
        "editorToolbar": "ui.richText.commands@1",
        "propertyEditor": "ui.propertyEditor@1",
        "referencePicker": "ui.referencePicker@1",
        "attachmentGallery": "ui.attachments@1",
        "revisionBrowser": "ui.revisions@1",
        "graph": "ui.graph@1",
        "recordTable": "ui.recordTable@1",
        "recordBoard": "ui.recordBoard@1",
        "commandMenu": "ui.commandMenu@1",
        "canvas": "ui.canvas@1",
        "utilityTimer": "ui.utilityTimer@1",
        "utilityCalculator": "ui.utilityCalculator@1",
        "utilityConverter": "ui.utilityConverter@1",
    ]

    let productId: String
    let releaseVersion: String
    /// Package resources declared by the frontend (MPS contract: top-level
    /// `resources` with id / path / sha256, hash-verified at publish). An
    /// image/media node references one by id in its `resource` field.
    let resources: [ProductUIResource]
    let entry: String
    let hostRuntimeRange: String
    let sha256: String
    let raw: JSONValue
    let requiredCapabilities: [String]
    let optionalCapabilities: [String]
    /// The actions whose nested `functionInvoke` is exactly contract v1,
    /// keyed by action id. A `function.invoke` action with no entry here —
    /// a legacy flat shape from an already-installed package, or anything
    /// malformed — is disabled in the host, never guessed at and never a
    /// reason to refuse the rest of the frontend.
    var functionInvokes: [String: ProductUIFunctionInvoke] = [:]

    /// Whether this artifact declares governed record media. Inside one,
    /// the legacy arbitrary-URL image path is refused at parse and never
    /// rendered; outside one, existing packages are unchanged.
    var declaresGovernedMedia: Bool {
        !Set(requiredCapabilities + optionalCapabilities)
            .intersection(ProductUIGovernedMedia.capabilities).isEmpty
    }

    var routes: [JSONValue] { raw["routes"]?.array ?? [] }
    var views: [JSONValue] { raw["views"]?.array ?? [] }
    var actions: [JSONValue] { raw["actions"]?.array ?? [] }

    static func isValidRecordType(_ value: String) -> Bool {
        value.range(of: "^[a-z][a-z0-9-]{0,63}$", options: .regularExpression) != nil
    }

    /// Record types the verified frontend itself declares, in declaration
    /// order: view bindings, reference fields under each view root, then
    /// actions. Invalid names are dropped, never repaired by guessing.
    /// This is the truth activation stores, so a synthesised host manifest
    /// (the Hub historically wrote a single generic collection) cannot make
    /// a notes module query or write the wrong collection.
    var declaredRecordTypes: [String] {
        var types: [String] = []
        func add(_ value: String?) {
            guard let value, Self.isValidRecordType(value), !types.contains(value) else { return }
            types.append(value)
        }
        func walk(_ node: JSONValue) {
            add(node["field"]?["recordType"]?.string)
            node["children"]?.array?.forEach(walk)
        }
        for view in views {
            for binding in view["bindings"]?.array ?? [] { add(binding["recordType"]?.string) }
            if let viewRoot = view["root"] { walk(viewRoot) }
        }
        for action in actions { add(action["recordType"]?.string) }
        return types
    }

    var usesRecords: Bool {
        views.contains { view in
            (view["bindings"]?.array ?? []).contains { ($0["source"]?.string ?? "").hasPrefix("record.") }
        } || actions.contains { action in
            let family = action["family"]?.string ?? ""
            return family.hasPrefix("record.") || family.hasPrefix("media.")
        }
    }

    /// Collections to persist with the activated release. Explicit frontend
    /// declarations always win. A frontend with no record surface gets no
    /// collections. Only a legacy record frontend that declares no explicit
    /// type keeps the (validated) host fallback it was installed with.
    func activationCollections(fallback: [String]?) -> [String] {
        let declared = declaredRecordTypes
        if !declared.isEmpty { return declared }
        guard usesRecords else { return [] }
        var kept: [String] = []
        for value in fallback ?? [] where Self.isValidRecordType(value) && !kept.contains(value) {
            kept.append(value)
        }
        return kept
    }

    func resource(id: String) -> ProductUIResource? {
        resources.first { $0.id == id }
    }

    func view(id: String) -> JSONValue? {
        views.first { $0["id"]?.string == id }
    }

    func action(id: String) -> JSONValue? {
        actions.first { $0["id"]?.string == id }
    }

    func route(path: String) -> JSONValue? {
        routes.first { $0["path"]?.string == path }
    }

    func viewId(forRoute path: String) -> String? {
        if let exact = route(path: path)?["viewId"]?.string { return exact }
        return matchParameterizedRoute(path)?["viewId"]?.string ?? entry
    }

    func matchParameterizedRoute(_ path: String) -> JSONValue? {
        let incoming = path.split(separator: "/").map(String.init)
        for route in routes {
            guard let pattern = route["path"]?.string else { continue }
            let parts = pattern.split(separator: "/").map(String.init)
            guard parts.count == incoming.count else { continue }
            var ok = true
            for (expected, actual) in zip(parts, incoming) {
                if expected.hasPrefix(":") { continue }
                if expected != actual { ok = false; break }
            }
            if ok { return route }
        }
        return nil
    }

    func routeParameters(_ path: String) -> [String: String] {
        guard let route = matchParameterizedRoute(path) ?? route(path: path),
              let pattern = route["path"]?.string else { return [:] }
        var params: [String: String] = [:]
        let expected = pattern.split(separator: "/").map(String.init)
        let actual = path.split(separator: "/").map(String.init)
        guard expected.count == actual.count else { return [:] }
        for (exp, act) in zip(expected, actual) where exp.hasPrefix(":") {
            params[String(exp.dropFirst())] = act
        }
        return params
    }

    enum ParseError: Error, Equatable, LocalizedError {
        case oversized
        case invalidJSON
        case forbiddenField(String)
        case identityMismatch
        case missingEntry
        case unsupportedSchema
        case missingAccessibility
        case invalidUtility(String)
        case invalidGovernedMedia

        var errorDescription: String? {
            switch self {
            case .oversized: "The module frontend is larger than the 1 MiB Product UI limit."
            case .invalidJSON: "The module frontend is not valid JSON."
            case .forbiddenField(let key): "The module frontend contains forbidden field \(key)."
            case .identityMismatch: "The module frontend identity does not match the verified release."
            case .missingEntry: "The module frontend is missing its entry view."
            case .unsupportedSchema: "This module frontend uses an unsupported Product UI schema."
            case .missingAccessibility: "The module frontend is missing the host accessibility baseline."
            case .invalidUtility(let id): "The utility panel \(id) is not valid."
            case .invalidGovernedMedia:
                "The module frontend's record media is not valid (\(ProductUIGovernedMedia.diagnostic))."
            }
        }
    }

    static func parse(data: Data, productId: String, version: String) throws -> ProductUIDocument {
        guard data.count <= maxBytes else { throw ParseError.oversized }
        let sha256 = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        let raw: JSONValue
        do {
            raw = try JSONDecoder().decode(JSONValue.self, from: data)
        } catch {
            throw ParseError.invalidJSON
        }
        if let forbidden = firstForbidden(in: raw, path: "") { throw ParseError.forbiddenField(forbidden) }
        guard raw["schema"]?.string == schema,
              raw["frontendSchemaVersion"]?.string == "1.0.0" else { throw ParseError.unsupportedSchema }
        guard raw["productId"]?.string == productId, raw["releaseVersion"]?.string == version else {
            throw ParseError.identityMismatch
        }
        guard let entry = raw["entry"]?.string, !entry.isEmpty else { throw ParseError.missingEntry }
        let a11y = raw["accessibility"]
        guard a11y?["declaration"]?.string == "host-baseline-with-product-semantics",
              a11y?["screenReader"]?.bool == true,
              a11y?["scalableText"]?.bool == true,
              a11y?["keyboardNavigation"]?.bool == true,
              a11y?["reduceMotion"]?.bool == true else { throw ParseError.missingAccessibility }
        let required = (raw["capabilities"]?["required"]?.array ?? []).compactMap(\.string)
        let optional = (raw["capabilities"]?["optional"]?.array ?? []).compactMap(\.string)
        let resources = (raw["resources"]?.array ?? []).compactMap { item -> ProductUIResource? in
            guard let id = item["id"]?.string, !id.isEmpty,
                  let path = item["path"]?.string, !path.isEmpty,
                  let sha256 = item["sha256"]?.string, sha256.count == 64 else { return nil }
            return ProductUIResource(id: id, path: path, sha256: sha256, alt: item["alt"]?.string)
        }
        // Utility panels are bounded declarations, never programs. This is
        // the server validator's contract enforced again, fail closed, so
        // a package that never passed ingest gets no softer host: a known
        // kind, a closed key set, typed and bounded text/accessibility,
        // kind-correct options in range, its capability declared, and no
        // children, actions, bindings or formulas smuggled inside. Ids are
        // private-state keys, so they are unique across the whole frontend
        // (roots, states and fallbacks), at most 16 utilities total (16 x 3
        // state keys stays inside the 64-key state file), and a utility is
        // never a per-record template, where one declaration would render
        // one state-sharing instance per record. Anything else fails the
        // whole frontend rather than rendering a guess.
        let declared = Set(required + optional)
        let utilityCapabilities = [
            "utilityTimer": "ui.utilityTimer@1",
            "utilityCalculator": "ui.utilityCalculator@1",
            "utilityConverter": "ui.utilityConverter@1",
        ]
        var utilityIds: Set<String> = []
        var utilityCount = 0
        func boundedString(_ value: JSONValue?, max: Int) -> Bool {
            // UTF-16 length, matching the server's string length exactly.
            guard let text = value?.string else { return false }
            return (1...max).contains(text.utf16.count)
        }
        func checkUtility(_ node: JSONValue, inTemplate: Bool) throws {
            let type = node["type"]?.string ?? ""
            if type.hasPrefix("utility") {
                utilityCount += 1
                let id = node["id"]?.string ?? ""
                guard case .object(let fields) = node,
                      let capability = utilityCapabilities[type],
                      !inTemplate, utilityCount <= 16,
                      Set(fields.keys).isSubset(of: ["id", "type", "text", "accessibility", "presets", "category"]),
                      id.range(of: "^[a-z][a-z0-9-]{0,63}$", options: .regularExpression) != nil,
                      !utilityIds.contains(id),
                      declared.contains(capability),
                      fields["text"] == nil || boundedString(fields["text"], max: 120)
                else { throw ParseError.invalidUtility(id.isEmpty ? type : id) }
                if let accessibility = fields["accessibility"] {
                    guard case .object(let semantics) = accessibility,
                          Set(semantics.keys).isSubset(of: ["label", "role"]),
                          semantics["label"] == nil || boundedString(semantics["label"], max: 200),
                          semantics["role"] == nil || boundedString(semantics["role"], max: 32)
                    else { throw ParseError.invalidUtility(id.isEmpty ? type : id) }
                }
                if type == "utilityTimer" {
                    guard fields["category"] == nil else { throw ParseError.invalidUtility(id.isEmpty ? type : id) }
                    if let declaredPresets = fields["presets"] {
                        guard let presets = declaredPresets.array,
                              (1...8).contains(presets.count) else { throw ParseError.invalidUtility(id.isEmpty ? type : id) }
                        let seconds = presets.compactMap(\.number)
                        guard seconds.count == presets.count,
                              Set(seconds).count == seconds.count,
                              seconds.allSatisfy({ $0 == $0.rounded() && $0 >= 1 && $0 <= 86_400 })
                        else { throw ParseError.invalidUtility(id.isEmpty ? type : id) }
                    }
                } else {
                    guard fields["presets"] == nil else { throw ParseError.invalidUtility(id.isEmpty ? type : id) }
                    if type == "utilityConverter" {
                        guard UtilityPanelLogic.converterCategories.contains(node["category"]?.string ?? "")
                        else { throw ParseError.invalidUtility(id.isEmpty ? type : id) }
                    } else {
                        guard fields["category"] == nil else { throw ParseError.invalidUtility(id.isEmpty ? type : id) }
                    }
                }
                utilityIds.insert(id)
            }
            let childTemplate = inTemplate || ["recordList", "list"].contains(type)
            for child in node["children"]?.array ?? [] { try checkUtility(child, inTemplate: childTemplate) }
            if let fallback = node["fallback"] { try checkUtility(fallback, inTemplate: inTemplate) }
        }
        for view in raw["views"]?.array ?? [] {
            if let root = view["root"] { try checkUtility(root, inTemplate: false) }
            if case .object(let states)? = view["states"] {
                for state in states.values { try checkUtility(state, inTemplate: false) }
            }
        }
        // Governed record media v1, re-validated whole: exact nested
        // objects, a declared capability, a same-view record binding whose
        // mediaRoles cover every role, one player per view, no URL source
        // anywhere in a governed-media artifact, and the bounded query and
        // attach extensions. The keys did not exist before v1, so nothing
        // installed can be refused for a legacy shape; a package using none
        // of them passes untouched.
        guard ProductUIGovernedMedia.validate(raw: raw, required: required, optional: optional)
        else { throw ParseError.invalidGovernedMedia }
        return ProductUIDocument(
            productId: productId,
            releaseVersion: version,
            resources: resources,
            entry: entry,
            hostRuntimeRange: raw["hostRuntime"]?["versionRange"]?.string ?? ">=1.0.0",
            sha256: sha256,
            raw: raw,
            requiredCapabilities: required,
            optionalCapabilities: optional,
            functionInvokes: ProductUIFunctionInvokeContract.parse(raw: raw, productId: productId)
        )
    }

    private static func firstForbidden(in value: JSONValue, path: String) -> String? {
        switch value {
        case .object(let object):
            for key in object.keys {
                let lowered = key.lowercased()
                if forbiddenKeys.contains(lowered) { return path.isEmpty ? key : "\(path).\(key)" }
                if let found = firstForbidden(in: object[key]!, path: path.isEmpty ? key : "\(path).\(key)") {
                    return found
                }
            }
        case .array(let items):
            for (index, item) in items.enumerated() {
                if let found = firstForbidden(in: item, path: "\(path)[\(index)]") { return found }
            }
        default:
            break
        }
        return nil
    }
}

/// One package resource declared by a Product UI frontend. The bytes live in
/// the verified installed package on device; the host serves them only after
/// re-verifying the package and the resource's own SHA-256 (B-D1).
struct ProductUIResource: Equatable, Sendable {
    let id: String
    let path: String
    let sha256: String
    let alt: String?
}

enum ModuleRuntimeKind: String, Sendable {
    case bundledReactNative
    /// A separate verified bundle in its own factory/Hermes realm.
    case downloadedReactNative
    case declarativeProductUI
    case webGame
}

enum ProductUIProvenance: String, Sendable {
    case native
    case fallback
    case emulated
    case unavailable
}
