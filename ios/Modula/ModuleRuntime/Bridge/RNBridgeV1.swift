import Foundation
import CoreFoundation

/// RN bridge v1 actions (docs/architecture/rn-host-v1.md section 4),
/// additive on the 0.1.0 wire: one JSON envelope, exact keys, closed
/// actions, host-written errors. JavaScript never supplies a URL, a
/// header, an account, a path, an asset id or a native method name, and
/// every server action reuses the contract the declarative host already
/// proved instead of a parallel RN one:
///
///  - `records.query` builds the Governed Record Media v1 binding and
///    lets `ProductUIGovernedMedia` validate it and build the path, so
///    declared filterable/sortable fields, typed sort, reference filters
///    and `mediaRoles` (at most 4) have exactly one implementation and
///    the server stays the authority on which fields exist;
///  - `function.invoke` reuses `ProductUIFunctionInvokeContract`'s
///    governed-id rule, endpoint and outcome rule. The mutation id is
///    host-generated per attempt; the server checks the installed
///    release, the schema and the permission review.
///
/// Deliberately absent, because no contract exists to reuse: a media
/// host component or attach (RN needs a Fabric codegen component; the
/// governed bytes path exists, the component does not), AI,
/// notifications, clipboard, files, biometrics, background work, and
/// any generic request/invoke/fetch action, ever.
enum RNBridgeV1 {
    static let recordsQuery = "records.query"
    static let functionInvoke = "function.invoke"
    static let settingsOwn = "settings.own"
    static let surfaceClose = "surface.close"
    static let surfaceResize = "surface.resizeRequest"
    static let shareHost = "share.host"
    static let diagnosticsLog = "diagnostics.log"

    static let actions: Set<String> = [
        recordsQuery, functionInvoke, settingsOwn, surfaceClose,
        surfaceResize, shareHost, diagnosticsLog,
    ]
    /// Actions that hold an in-flight quota slot like the record actions.
    static let backendActions: Set<String> = [recordsQuery, functionInvoke]

    static func jsonValue(_ value: Any) -> JSONValue? {
        guard JSONSerialization.isValidJSONObject(["v": value]),
              let data = try? JSONSerialization.data(withJSONObject: ["v": value]),
              let decoded = try? JSONDecoder().decode(JSONValue.self, from: data)
        else { return nil }
        return decoded["v"]
    }

    // MARK: - records.query

    static func recordsQueryRequest(params: [String: Any], manifest: ModuleManifest) -> ModuleBackendRequest? {
        let allowed: Set<String> = [
            "collection", "recordState", "limit", "sort", "direction",
            "filters", "mediaRoles", "continueWatching", "query", "cursor",
        ]
        guard Set(params.keys).isSubset(of: allowed),
              let collection = params["collection"] as? String,
              manifest.collections?.contains(collection) == true
        else { return nil }
        // Filters are scalars only here. The declarative contract also
        // allows a route-parameter object; an RN surface has no host
        // route, so an object filter is refused, never dropped.
        if let filters = params["filters"] {
            guard let filters = filters as? [String: Any],
                  filters.values.allSatisfy({ !($0 is [String: Any]) && !($0 is [Any]) })
            else { return nil }
        }
        var query: [String: JSONValue] = [:]
        for key in ["recordState", "limit", "sort", "direction", "filters", "mediaRoles", "continueWatching"] {
            if let value = params[key] {
                guard let converted = jsonValue(value) else { return nil }
                query[key] = converted
            }
        }
        // Always a governed extension, never the legacy path: without a
        // trigger key the shared validator would treat filters and limit
        // as legacy and the list path would silently ignore them, which
        // is a wider query than the contribution asked for.
        if query["continueWatching"] == nil, query["sort"] == nil {
            query["sort"] = .string("updatedAt")
        }
        let binding = JSONValue.object([
            "source": .string("record.query"),
            "recordType": .string(collection),
            "query": .object(query),
        ])
        guard case .valid = ProductUIGovernedMedia.queryExtension(of: binding) else { return nil }
        var search = ""
        if let value = params["query"] {
            guard let value = value as? String else { return nil }
            search = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard search.count <= 200,
                  !search.contains(where: { $0.isNewline || $0.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) } })
            else { return nil }
        }
        var cursor: String?
        if let value = params["cursor"] {
            guard let value = value as? String,
                  value.range(of: "^[0-9]{1,10}$", options: .regularExpression) != nil
            else { return nil }
            cursor = value
        }
        let state = query["recordState"]?.string ?? "active"
        guard let path = ProductUIGovernedMedia.recordListPath(
            moduleId: manifest.id, type: collection, state: state, binding: binding,
            routeParams: [:], search: search, sortPicker: "updatedAt", cursor: cursor)
        else { return nil }
        return ModuleBackendRequest(method: "GET", path: path, body: nil)
    }

    /// Governed media DTOs reach JS as presentation metadata only:
    /// a `media` array whose entries carry an asset or binding id is
    /// reduced to the allowlisted fields below, so ids and any URL on
    /// those entries stay host-side. The honest limit: this recognises
    /// that one DTO shape. A URL or id the server puts anywhere else in
    /// a reply, or in a record's own fields, passes through untouched
    /// -- the server contract is what must not send one. Until the
    /// Fabric host component exists a contribution cannot draw the
    /// bytes at all, which the contract document says plainly.
    static func sanitizedForJavaScript(_ value: JSONValue) -> JSONValue {
        switch value {
        case .array(let items):
            return .array(items.map(sanitizedForJavaScript))
        case .object(let object):
            var out: [String: JSONValue] = [:]
            for (key, item) in object {
                if key == "media", let media = item.array,
                   media.contains(where: { $0["assetId"] != nil || $0["bindingId"] != nil }) {
                    let kept: Set<String> = [
                        "role", "order", "kind", "contentType", "size", "width", "height",
                        "durationSeconds", "hasThumbnail", "hasPreview", "caption", "progress",
                    ]
                    out[key] = .array(media.map { entry in
                        guard case .object(let fields) = entry else { return .object([:]) }
                        return .object(fields.filter { kept.contains($0.key) })
                    })
                } else {
                    out[key] = sanitizedForJavaScript(item)
                }
            }
            return .object(out)
        default:
            return value
        }
    }

    // MARK: - function.invoke

    static func functionInvokeRequest(params: [String: Any], manifest: ModuleManifest,
                                      mutationID: String = UUID().uuidString) -> ModuleBackendRequest? {
        guard Set(params.keys) == ["functionId", "functionVersion", "input"],
              let functionID = params["functionId"] as? String,
              ProductUIFunctionInvokeContract.isGovernedFunctionId(functionID, productId: manifest.id),
              let version = params["functionVersion"] as? String,
              version.range(of: #"^(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)(?:-[0-9A-Za-z.-]+)?(?:\+[0-9A-Za-z.-]+)?$"#,
                            options: .regularExpression) != nil,
              let input = params["input"] as? [String: Any], input.count <= 24,
              input.keys.allSatisfy({ ProductUIFunctionInvokeContract.isPropertyName($0) }),
              case .object(let converted)? = jsonValue(input)
        else { return nil }
        let invoke = ProductUIFunctionInvoke(functionId: functionID, functionVersion: version,
                                             inputBindings: [], onSuccess: .stay(message: nil))
        guard let path = ProductUIFunctionInvokeContract.path(moduleId: manifest.id, invoke: invoke)
        else { return nil }
        return ModuleBackendRequest(
            method: "POST", path: path,
            body: .object(["input": .object(converted), "mutationId": .string(mutationID)]))
    }

    // MARK: - Host-local actions

    enum SettingsOperation: Equatable {
        case get, clear, set([String: JSONValue])
    }

    static func settingsOperation(params: [String: Any]) -> SettingsOperation? {
        switch params["operation"] as? String {
        case "get":
            return Set(params.keys) == ["operation"] ? .get : nil
        case "clear":
            return Set(params.keys) == ["operation"] ? .clear : nil
        case "set":
            guard Set(params.keys) == ["operation", "values"],
                  let values = params["values"] as? [String: Any],
                  case .object(let converted)? = jsonValue(values)
            else { return nil }
            return .set(converted)
        default:
            return nil
        }
    }

    /// The host presents its own sheet with text alone. No URL parameter
    /// exists, so a contribution cannot dress a link up as Modula's, and
    /// the person cancelling the sheet is the consent decision.
    static func shareText(params: [String: Any]) -> String? {
        guard Set(params.keys) == ["text"], let text = params["text"] as? String else { return nil }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (1...2_000).contains(trimmed.count),
              !trimmed.unicodeScalars.contains(where: {
                  CharacterSet.controlCharacters.contains($0) && $0 != "\n" && $0 != "\t"
              })
        else { return nil }
        return trimmed
    }

    /// A code, never free text: diagnostics must not become a way to put
    /// user data in the app log.
    static func logEntry(params: [String: Any]) -> (level: String, code: String)? {
        guard Set(params.keys) == ["level", "code"],
              let level = params["level"] as? String, ["info", "warning", "error"].contains(level),
              let code = params["code"] as? String,
              code.range(of: "^[a-z][a-z0-9_.-]{0,63}$", options: .regularExpression) != nil
        else { return nil }
        return (level, code)
    }

    /// A request, not a decision: the placement clamps or refuses it.
    static func resizeHeight(params: [String: Any]) -> Double? {
        guard Set(params.keys) == ["height"],
              let number = params["height"] as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID(),
              number.doubleValue.isFinite, (80...1_200).contains(number.doubleValue)
        else { return nil }
        return number.doubleValue
    }
}

// MARK: - records.own@1

/// The governed expansion of the MPS 1.1 capability `records.own@1`
/// (modula-product-standard `REACT_NATIVE_RECORDS_OWN`, MPS #22):
/// private, personal-account-only, online-only own records over the
/// existing bridge actions -- no new CRUD wire, no durable RN records
/// cache and no queued writes are created anywhere in this slice.
///
/// Declaring the capability grants nothing. The expansion below is
/// the whole grant: an action reaches a session only when the exact
/// per-collection permission the server already uses,
/// `records:module.<productId>.<collection>:read|write|delete`, was
/// granted for the exact installed release (the install descriptor's
/// reviewed permissions; for a descriptor-less bundled or Debug local
/// session, the host manifest's own declared permissions) AND the
/// collection is one the manifest declares. A loose `records:*`
/// grant, `storage:records`, another product's permission, or a
/// permission for an undeclared collection expands to nothing --
/// the `records.own@1` analogue of the loose-prefix bypass the MPS
/// review closed must not reopen here.
///
/// Replies on a records.own session are normalised to the canonical
/// contract -- record `{id, collection, schemaVersion, revision,
/// data, createdAt, updatedAt, deletedAt}` and page `{items,
/// nextCursor, limit}` -- from the server's existing rows, without
/// changing what declarative clients receive. A row that cannot be
/// normalised fails the reply closed; nothing is fabricated.
enum RecordsOwn {
    static let capability = "records.own@1"

    static let list = "backend.records.list"
    static let query = RNBridgeV1.recordsQuery
    static let get = "backend.records.get"
    static let create = "backend.records.create"
    static let update = "backend.records.update"
    static let delete = "backend.records.delete"
    /// The MPS action list, in contract order.
    static let actions: Set<String> = [list, query, get, create, update, delete]

    enum Access: String, CaseIterable {
        case read, write, delete

        /// Read also covers the governed query; delete is its own
        /// reviewed permission, never collapsed into write (a soft
        /// delete with its own revision check).
        var actions: Set<String> {
            switch self {
            case .read: return [RecordsOwn.list, RecordsOwn.query, RecordsOwn.get]
            case .write: return [RecordsOwn.create, RecordsOwn.update]
            case .delete: return [RecordsOwn.delete]
            }
        }
    }

    /// The exact per-collection permission id, MPS
    /// `reactNativeRecordPermission`.
    static func permission(productId: String, collection: String, access: Access) -> String {
        "records:module.\(productId).\(collection):\(access.rawValue)"
    }

    /// Parses ONLY the exact form above for this product. The
    /// collection pattern is the MPS one (local, never dotted, never
    /// `module.*`), so a parsed permission can never be ambiguous
    /// about which product or collection it names.
    static func parsePermission(_ permission: String, productId: String)
        -> (collection: String, access: Access)?
    {
        for access in Access.allCases {
            let suffix = ":\(access.rawValue)"
            guard permission.hasSuffix(suffix) else { continue }
            let prefix = "records:module.\(productId)."
            let body = permission.dropLast(suffix.count)
            guard body.hasPrefix(prefix) else { return nil }
            let collection = String(body.dropFirst(prefix.count))
            guard collection.range(of: "^[a-z][a-z0-9-]{0,63}$", options: .regularExpression) != nil
            else { return nil }
            return (collection, access)
        }
        return nil
    }

    /// Collection -> exact bridge actions the review granted.
    /// Anything not in this map is denied for a records.own session,
    /// however the action-level grant set was populated.
    static func expansion(productId: String, declaredCollections: [String],
                          grantedPermissions: [String]) -> [String: Set<String>] {
        var grants: [String: Set<String>] = [:]
        for permission in grantedPermissions {
            guard let parsed = parsePermission(permission, productId: productId),
                  declaredCollections.contains(parsed.collection) else { continue }
            grants[parsed.collection, default: []].formUnion(parsed.access.actions)
        }
        return grants
    }

    static func allows(action: String, collection: String?, grants: [String: Set<String>]) -> Bool {
        guard actions.contains(action) else { return true }
        guard let collection, let granted = grants[collection] else { return false }
        return granted.contains(action)
    }

    /// records.query under records.own@1: v1 refuses `mediaRoles` and
    /// `continueWatching` outright (the server does not reserve them
    /// for this contract) and any record state other than active, and
    /// the collection must carry the read grant. Everything else
    /// reuses the one governed query builder.
    static func queryRequest(params: [String: Any], manifest: ModuleManifest,
                             grants: [String: Set<String>]) -> ModuleBackendRequest? {
        guard params["mediaRoles"] == nil, params["continueWatching"] == nil,
              params["recordState"] == nil || (params["recordState"] as? String) == "active",
              let collection = params["collection"] as? String,
              grants[collection]?.contains(query) == true
        else { return nil }
        return RNBridgeV1.recordsQueryRequest(params: params, manifest: manifest)
    }

    // MARK: Canonical response normalisation

    /// One server row -> the canonical record. Accepts the row's
    /// camelCase and snake_case spellings and derives `schemaVersion`
    /// from `schemaRef` (`<productId>/<collection>@<version>`) when
    /// the row carries the ref instead of the version. A row naming a
    /// different collection than the host resolved, or missing an
    /// essential field, normalises to nothing: the reply fails closed
    /// rather than inventing a value.
    static func normalizedRecord(_ value: JSONValue, collection: String) -> JSONValue? {
        guard case .object(let row) = value,
              let id = (row["id"] ?? row["recordId"] ?? row["record_id"])?.string,
              let revision = row["revision"]?.number,
              let createdAt = (row["createdAt"] ?? row["created_at"])?.string,
              let updatedAt = (row["updatedAt"] ?? row["updated_at"])?.string
        else { return nil }
        // Record data is an object by contract; a scalar or array
        // payload is a server contract break, not a record.
        guard case .object(let dataFields)? = row["data"] else { return nil }
        let data: JSONValue = .object(dataFields)
        if let rowCollection = row["collection"]?.string, rowCollection != collection { return nil }
        let schemaRef = (row["schemaRef"] ?? row["schema_ref"])?.string
        let schemaVersion = row["schemaVersion"]?.string
            ?? schemaRef?.split(separator: "@").last.map(String.init)
        guard let schemaVersion, !schemaVersion.isEmpty else { return nil }
        let deletedAt: JSONValue
        if case .string(let stamp)? = row["deletedAt"] ?? row["deleted_at"] {
            deletedAt = .string(stamp)
        } else {
            deletedAt = .null
        }
        return .object([
            "id": .string(id), "collection": .string(collection),
            "schemaVersion": .string(schemaVersion), "revision": .number(revision),
            "data": data, "createdAt": .string(createdAt), "updatedAt": .string(updatedAt),
            "deletedAt": deletedAt,
        ])
    }

    /// One server page -> `{items, nextCursor, limit}`. Every item
    /// must normalise; a page is never partially rewritten.
    static func normalizedPage(_ value: JSONValue, collection: String) -> JSONValue? {
        guard case .object(let page) = value, let items = page["items"]?.array else { return nil }
        var normalized: [JSONValue] = []
        for item in items {
            guard let record = normalizedRecord(item, collection: collection) else { return nil }
            normalized.append(record)
        }
        return .object([
            "items": .array(normalized),
            "nextCursor": page["nextCursor"]?.string.map(JSONValue.string) ?? .null,
            "limit": .number(page["limit"]?.number ?? Double(normalized.count)),
        ])
    }

    /// The reply a records.own action returns to JavaScript. Delete's
    /// server acknowledgement (`{deleted, recordId, revision}`) maps
    /// to a tombstone acknowledgement with the same facts; no
    /// `deletedAt` timestamp is fabricated for it.
    static func normalizedReply(action: String, collection: String, value: JSONValue) -> JSONValue? {
        switch action {
        case list, query:
            return normalizedPage(value, collection: collection)
        case get, create, update:
            return normalizedRecord(value, collection: collection)
        case delete:
            guard case .object(let ack) = value, ack["deleted"]?.bool == true,
                  let id = (ack["recordId"] ?? ack["id"])?.string,
                  let revision = ack["revision"]?.number else { return nil }
            return .object([
                "id": .string(id), "collection": .string(collection),
                "revision": .number(revision), "deleted": .bool(true),
            ])
        default:
            return value
        }
    }
}
