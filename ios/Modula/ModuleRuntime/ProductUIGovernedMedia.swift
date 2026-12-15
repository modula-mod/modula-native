import Foundation

/// Governed Record Media v1 — the native half of the StoryLoom runtime
/// audit contract (`AUDIT-AND-CONTRACT.md`, 2026-12-15), in the exact style
/// of `function.invoke` v1: a nested versioned object, exhaustive keys, one
/// diagnostic code, fail closed, no defaults invented by either side.
///
/// A package never names a URL, host, path, asset id or code. It names a
/// binding, a role and bounded presentation. The server supplies ids in the
/// media DTO; the host builds every request from its configured origin and
/// the bearer travels only in a header to that origin, never in a URL.
///
/// The server validator rejects a new package that is not exactly this
/// shape, but stored frontends are not re-validated when served, so this
/// host re-validates the whole contract on device. Unlike a legacy
/// `function.invoke` action, a governed-media construct has no legacy form
/// an installed package could legitimately carry — the keys did not exist
/// before v1 — so anything malformed refuses the frontend rather than
/// rendering a guess, exactly like a malformed utility panel. Packages that
/// declare neither capability and use none of the new keys are untouched:
/// the legacy arbitrary-URL image path is not cut off by this contract
/// (that needs an inventory, a migration path and an explicit compatibility
/// decision first), it is only refused inside governed-media artifacts.
enum ProductUIGovernedMedia {
    static let diagnostic = "MPS-FRONTEND-MEDIA-001"
    static let recordImageCapability = "media.recordImage@1"
    static let playbackCapability = "media.playback@1"
    static let capabilities: Set<String> = [recordImageCapability, playbackCapability]

    enum Aspect: String, Equatable, Sendable { case portrait, landscape, square, natural }
    enum Variant: String, Equatable, Sendable { case thumbnail, preview }
    enum Presentation: String, Equatable, Sendable { case inline, fullscreen }
    enum Autoplay: String, Equatable, Sendable { case never, muted }
    enum ProgressMode: String, Equatable, Sendable { case none, device, account }

    struct ImageNode: Equatable, Sendable {
        let binding: String
        let role: String
        let variant: Variant
        let aspect: Aspect
        let altField: String
    }

    struct PlaybackNode: Equatable, Sendable {
        let binding: String
        let role: String
        let posterRole: String
        let presentation: Presentation
        let autoplay: Autoplay
        let loop: Bool
        let miniPlayer: Bool
        let pictureInPicture: Bool
        let progress: ProgressMode
        let titleField: String
    }

    enum Node: Equatable, Sendable {
        case image(ImageNode)
        case playback(PlaybackNode)

        var binding: String {
            switch self {
            case .image(let node): node.binding
            case .playback(let node): node.binding
            }
        }

        var capability: String {
            switch self {
            case .image: recordImageCapability
            case .playback: playbackCapability
            }
        }

        /// Every role the binding's `mediaRoles` must cover.
        var roles: [String] {
            switch self {
            case .image(let node): [node.role]
            case .playback(let node): [node.role, node.posterRole]
            }
        }
    }

    enum Accept: String, Equatable, Sendable { case image, video, audio, file }
    enum Cardinality: String, Equatable, Sendable { case one, many }
    enum AttachSource: String, Equatable, Sendable { case files, photos, photosOrFiles }

    /// Attach v1, extending `media.attach`. A `media.attach` action without
    /// this object stays the legacy attachment-only path (role
    /// `attachment`, files only); one with it is exactly this shape or the
    /// frontend is refused.
    struct Attach: Equatable, Sendable {
        let role: String
        let accept: Accept
        let cardinality: Cardinality
        let source: AttachSource

        /// Server-authoritative limits, stated by the host before upload:
        /// 20 MiB images, 100 MiB everything else (the upload body cap).
        var maximumBytes: Int { accept == .image ? 20 * 1_024 * 1_024 : 100 * 1_024 * 1_024 }
        var limitLabel: String { accept == .image ? "up to 20 MB" : "up to 100 MB" }
    }

    // MARK: - Query extension

    struct Filter: Equatable, Sendable {
        enum Value: Equatable, Sendable {
            case scalar(JSONValue)
            case routeParam(String)
        }
        let field: String
        let value: Value
    }

    /// The bounded query extension a `record.query` / `record.detail`
    /// binding may declare. Present only on the server validator's exact
    /// trigger — `mediaRoles`, `sort`, `direction`, `continueWatching`, or
    /// a route-parameter filter. `limit` and plain `filters` predate the
    /// contract (the stored Vault and Tasks frontends carry both, and a
    /// `record.revisions` limit besides), so neither ever triggers it by
    /// itself: a limit is honoured only inside an otherwise governed
    /// extension, and a legacy binding's client-side filters keep their
    /// old behaviour exactly, because its fields were never promised to be
    /// server-filterable. The stored fixtures carry no query `sort` or
    /// `direction` at all (only the host's `sortParam`), which is what
    /// makes those two safe triggers.
    struct QueryExtension: Equatable, Sendable {
        var mediaRoles: [String] = []
        var sort: String?
        var direction: String?
        var limit: Int?
        var filters: [Filter] = []
        var continueWatching = false
    }

    enum QueryParse: Equatable, Sendable {
        case none
        case invalid
        case valid(QueryExtension)
    }

    /// The server validator's `MEDIA_QUERY_KEYS`, exactly. `limit` is
    /// deliberately not here.
    static let queryExtensionKeys: Set<String> = [
        "mediaRoles", "sort", "direction", "continueWatching",
    ]

    /// The closed record-state vocabulary a governed binding may name.
    static let recordStates: Set<String> = ["active", "deleted"]

    // MARK: - Shape rules

    static func matches(_ value: String, _ pattern: String) -> Bool {
        value.range(of: pattern, options: .regularExpression) != nil
    }

    static func isRole(_ value: String) -> Bool { matches(value, "^[a-z][a-z0-9-]{0,31}$") }

    static func isBindingId(_ value: String) -> Bool {
        matches(value, "^[a-zA-Z][a-zA-Z0-9_-]{0,127}$")
    }

    /// One top-level record field, text only — the same property rule
    /// `function.invoke` uses, so no dots, brackets or prototype names.
    static func isFieldName(_ value: String) -> Bool {
        ProductUIFunctionInvokeContract.isPropertyName(value)
    }

    /// The governed node a JSON node exactly is, or nil. Shape only: which
    /// bindings exist in the view, whether the capability is declared and
    /// whether the roles are covered are `validate`'s job, run once at
    /// document parse. The renderer re-parses the shape it was handed, so a
    /// node that somehow never passed validation still renders nothing.
    static func node(from node: JSONValue) -> Node? {
        guard case .object(let keys) = node,
              Set(keys.keys) == ["type", "capability", "recordMedia"]
                || Set(keys.keys) == ["type", "capability", "recordMedia", "fallback"],
              case .object(let media)? = keys["recordMedia"],
              media["contractVersion"]?.string == "1",
              let binding = media["binding"]?.string, isBindingId(binding),
              let role = media["role"]?.string, isRole(role)
        else { return nil }
        switch keys["type"]?.string {
        case "image":
            guard keys["capability"]?.string == recordImageCapability,
                  Set(media.keys) == ["contractVersion", "binding", "role", "variant", "aspect", "altField"],
                  let variant = media["variant"]?.string.flatMap(Variant.init(rawValue:)),
                  let aspect = media["aspect"]?.string.flatMap(Aspect.init(rawValue:)),
                  let altField = media["altField"]?.string, isFieldName(altField)
            else { return nil }
            return .image(ImageNode(
                binding: binding, role: role, variant: variant, aspect: aspect, altField: altField
            ))
        case "media":
            guard keys["capability"]?.string == playbackCapability,
                  Set(media.keys) == [
                      "contractVersion", "binding", "role", "posterRole", "presentation",
                      "autoplay", "loop", "miniPlayer", "pictureInPicture", "progress", "titleField",
                  ],
                  let posterRole = media["posterRole"]?.string, isRole(posterRole),
                  let presentation = media["presentation"]?.string.flatMap(Presentation.init(rawValue:)),
                  let autoplay = media["autoplay"]?.string.flatMap(Autoplay.init(rawValue:)),
                  // Muted autoplay is an inline-only declaration; a
                  // fullscreen player starts because a person opened it.
                  autoplay == .never || presentation == .inline,
                  let loop = media["loop"]?.bool,
                  let miniPlayer = media["miniPlayer"]?.bool,
                  let pictureInPicture = media["pictureInPicture"]?.bool,
                  let progress = media["progress"]?.string.flatMap(ProgressMode.init(rawValue:)),
                  let titleField = media["titleField"]?.string, isFieldName(titleField)
            else { return nil }
            return .playback(PlaybackNode(
                binding: binding, role: role, posterRole: posterRole,
                presentation: presentation, autoplay: autoplay, loop: loop,
                miniPlayer: miniPlayer, pictureInPicture: pictureInPicture,
                progress: progress, titleField: titleField
            ))
        default:
            return nil
        }
    }

    /// The governed attach an action exactly declares, or nil. The action
    /// keys are closed too: a legacy key smuggled beside `mediaAttach`
    /// (a flat `role`, a `url`, a `capability`) refuses the action rather
    /// than competing with the one source of truth.
    static func attach(from action: JSONValue) -> Attach? {
        guard case .object(let keys) = action,
              Set(keys.keys).isSubset(of: [
                  "id", "family", "label", "icon", "recordType", "mediaAttach",
              ]),
              keys["mediaAttach"] != nil,
              let id = keys["id"]?.string, !id.isEmpty,
              keys["family"]?.string == "media.attach",
              keys["label"] == nil || keys["label"]?.string != nil,
              let recordType = keys["recordType"]?.string,
              ProductUIDocument.isValidRecordType(recordType),
              case .object(let attach)? = keys["mediaAttach"],
              Set(attach.keys) == ["contractVersion", "role", "accept", "cardinality", "source"],
              attach["contractVersion"]?.string == "1",
              let role = attach["role"]?.string, isRole(role),
              let accept = attach["accept"]?.string.flatMap(Accept.init(rawValue:)),
              let cardinality = attach["cardinality"]?.string.flatMap(Cardinality.init(rawValue:)),
              let source = attach["source"]?.string.flatMap(AttachSource.init(rawValue:)),
              // The photo library holds images and videos, nothing else.
              source == .files || accept == .image || accept == .video
        else { return nil }
        if let icon = keys["icon"] {
            guard let text = icon.string, (1...80).contains(text.utf16.count),
                  !["http:", "https:", "data:", "javascript:"].contains(where: { text.lowercased().contains($0) })
            else { return nil }
        }
        return Attach(role: role, accept: accept, cardinality: cardinality, source: source)
    }

    /// A binding's query extension, strictly. `record.detail` may ask for
    /// media roles and nothing else new; any other source may ask for none
    /// of it. A governed binding also names a real record type and, when
    /// it names a state, one word of the closed vocabulary — a package
    /// must not shape host paths. Unknown legacy query keys are left
    /// alone — the query object predates this contract and was never
    /// closed.
    static func queryExtension(
        of binding: JSONValue, routeParamNames: Set<String>? = nil
    ) -> QueryParse {
        let source = binding["source"]?.string ?? ""
        guard case .object(let query)? = binding["query"] else {
            return binding["query"] == nil ? .none : .invalid
        }
        let newKeys = Set(query.keys).intersection(queryExtensionKeys)
        let filtersValue = query["filters"]
        let hasRouteParamFilter: Bool = {
            guard case .object(let filters)? = filtersValue else { return false }
            return filters.values.contains { $0["routeParam"] != nil }
        }()
        // The server validator's exact trigger: a limit, plain filters or
        // a record state alone stay the legacy rules, in a governed
        // artifact or not, on any source — a stored `record.revisions`
        // limit is not this contract's to refuse.
        let present = !newKeys.isEmpty || hasRouteParamFilter
        guard present else { return .none }
        guard ["record.query", "record.detail"].contains(source),
              let recordType = binding["recordType"]?.string,
              ProductUIDocument.isValidRecordType(recordType),
              query["recordState"] == nil
                || query["recordState"]?.string.map { recordStates.contains($0) } == true
        else { return .invalid }
        if source == "record.detail" {
            // The detail endpoint joins media roles and nothing else, so
            // filters it would silently ignore are refused here rather
            // than accepted and dropped.
            guard newKeys.isSubset(of: ["mediaRoles"]), filtersValue == nil else { return .invalid }
        }
        var parsed = QueryExtension()
        if let declared = query["mediaRoles"] {
            guard let roles = declared.array, (1...4).contains(roles.count) else { return .invalid }
            let names = roles.compactMap(\.string)
            guard names.count == roles.count, Set(names).count == names.count,
                  names.allSatisfy(isRole) else { return .invalid }
            parsed.mediaRoles = names
        }
        if let sort = query["sort"] {
            guard let name = sort.string, isFieldName(name) else { return .invalid }
            parsed.sort = name
        }
        if let direction = query["direction"] {
            guard let name = direction.string, ["asc", "desc"].contains(name) else { return .invalid }
            parsed.direction = name
        }
        if let limit = query["limit"] {
            guard let number = limit.number, number == number.rounded(),
                  number >= 1, number <= 100 else { return .invalid }
            parsed.limit = Int(number)
        }
        if let continueWatching = query["continueWatching"] {
            // Only ever true, newest progress first, and it must declare
            // the roles it renders.
            guard continueWatching.bool == true, parsed.sort == nil,
                  parsed.direction == nil, !parsed.mediaRoles.isEmpty
            else { return .invalid }
            parsed.continueWatching = true
        }
        if let filtersValue {
            guard case .object(let filters) = filtersValue, filters.count <= 6 else { return .invalid }
            for field in filters.keys.sorted() {
                guard isFieldName(field), let value = filters[field] else { return .invalid }
                switch value {
                case .string(let text):
                    guard text.utf16.count <= 500 else { return .invalid }
                    parsed.filters.append(Filter(field: field, value: .scalar(value)))
                case .number(let number):
                    guard number.isFinite else { return .invalid }
                    parsed.filters.append(Filter(field: field, value: .scalar(value)))
                case .bool, .null:
                    parsed.filters.append(Filter(field: field, value: .scalar(value)))
                case .object(let object):
                    // A route parameter, never an expression: exactly one
                    // key naming one parameter of the open route.
                    guard Set(object.keys) == ["routeParam"],
                          let name = object["routeParam"]?.string, isFieldName(name),
                          routeParamNames?.contains(name) ?? true
                    else { return .invalid }
                    parsed.filters.append(Filter(field: field, value: .routeParam(name)))
                default:
                    return .invalid
                }
            }
        }
        return .valid(parsed)
    }

    /// The wire parameters beyond limit/sort/direction, or nil when a
    /// route-parameter filter cannot be filled from the open route — the
    /// host then loads nothing for that binding rather than a wider query
    /// than the package declared. Filters ride the server's existing
    /// `filter.<field>=<JSON scalar>` form; a reference filter is the
    /// record id string, matched by the server against the structured
    /// reference it declared. Unknown, undeclared or non-filterable fields
    /// are the server's to refuse, from the collection definition only.
    static func queryItems(
        _ query: QueryExtension, routeParams: [String: String]
    ) -> [(String, String)]? {
        var items: [(String, String)] = []
        if !query.mediaRoles.isEmpty {
            items.append(("mediaRoles", query.mediaRoles.joined(separator: ",")))
        }
        if query.continueWatching { items.append(("continueWatching", "true")) }
        for filter in query.filters {
            let scalar: JSONValue
            switch filter.value {
            case .scalar(let value):
                scalar = value
            case .routeParam(let name):
                guard let value = routeParams[name], !value.isEmpty, value.utf16.count <= 256
                else { return nil }
                scalar = .string(value)
            }
            guard let data = try? JSONEncoder().encode(scalar),
                  let encoded = String(data: data, encoding: .utf8) else { return nil }
            items.append(("filter.\(filter.field)", encoded))
        }
        return items
    }

    // MARK: - Per-binding loads and host-built paths

    /// One record list the host loads for a view, and the cache key its
    /// answer lives under. A governed binding is its own load, always:
    /// two shelves of one type and state — continue watching beside all
    /// stories, chapters by episode beside chapters by date — have
    /// different filters, ordering and media roles, so one answer can
    /// never stand in for the other. Legacy bindings keep the shared
    /// `type|state` load they always had, and a referenced field type
    /// keeps its own unfiltered shared load for the picker.
    struct RecordQueryLoad: Equatable, Sendable {
        let key: String
        let type: String
        let state: String
        /// The binding that declared this load, or nil for a referenced
        /// field type no binding queries.
        let binding: JSONValue?
    }

    /// A governed binding's cache identity: type first, so the host's
    /// type-wide invalidation after an attach still reaches it, then the
    /// view, binding and route, length-prefixed so no id or route can
    /// spell another binding's key. The route is part of it because a
    /// route-parameter filter makes one view a different list per story.
    static func cacheKey(type: String, viewId: String, bindingId: String, route: String) -> String {
        let parts = [viewId, bindingId, route].map { "\($0.utf16.count):\($0)" }
        return "\(type)|governed|" + parts.joined(separator: "|")
    }

    /// The cache key of a binding that declares a valid query extension,
    /// or nil for a legacy binding, which keeps its shared key.
    static func governedCacheKey(binding: JSONValue, viewId: String, route: String) -> String? {
        guard let id = binding["id"]?.string,
              let type = binding["recordType"]?.string,
              case .valid = queryExtension(of: binding) else { return nil }
        return cacheKey(type: type, viewId: viewId, bindingId: id, route: route)
    }

    static func queryLoads(
        bindings: [JSONValue], referencedTypes: [String], viewId: String, route: String
    ) -> [RecordQueryLoad] {
        var loads: [RecordQueryLoad] = []
        var keys: Set<String> = []
        func append(_ load: RecordQueryLoad) {
            guard keys.insert(load.key).inserted else { return }
            loads.append(load)
        }
        for binding in bindings where binding["source"]?.string == "record.query" {
            guard let type = binding["recordType"]?.string,
                  ProductUIDocument.isValidRecordType(type) else { continue }
            let state = binding["query"]?["recordState"]?.string ?? "active"
            append(RecordQueryLoad(
                key: governedCacheKey(binding: binding, viewId: viewId, route: route)
                    ?? "\(type)|\(state)",
                type: type, state: state, binding: binding
            ))
        }
        for type in referencedTypes where ProductUIDocument.isValidRecordType(type) {
            append(RecordQueryLoad(key: "\(type)|active", type: type, state: "active", binding: nil))
        }
        return loads
    }

    /// The record a governed node may draw. A row record counts only
    /// when the template that produced it is the node's own binding —
    /// never another shelf's row, and never a fall-back to a selected
    /// record the node did not name.
    static func resolvedRecord(
        binding: String, row: ProductUIRecord?, rowBinding: String?,
        selected: ProductUIRecord?
    ) -> ProductUIRecord? {
        if let row { return rowBinding == binding ? row : nil }
        return selected
    }

    static func pathComponent(_ value: String) -> String? {
        guard !value.isEmpty else { return nil }
        return value.addingPercentEncoding(
            withAllowedCharacters: CharacterSet.urlPathAllowed
                .subtracting(CharacterSet(charactersIn: "/?#"))
        )
    }

    static func queryComponent(_ value: String) -> String? {
        value.addingPercentEncoding(
            withAllowedCharacters: CharacterSet.urlQueryAllowed
                .subtracting(CharacterSet(charactersIn: "&+=?#"))
        )
    }

    /// One binding's list path, built by the host alone. The record type
    /// is a validated name, every path and query component is
    /// percent-encoded — a legacy state or membership field can no more
    /// inject a parameter than a governed one can — and a limit counts
    /// only inside a governed extension, so a stored legacy 20 never
    /// shrinks a load the host used to make at 100. Nil when a governed
    /// route-parameter filter cannot be filled from the open route, or
    /// the binding's extension is not the contract: nothing loads,
    /// never a wider query.
    static func recordListPath(
        moduleId: String, type: String, state: String, binding: JSONValue?,
        routeParams: [String: String], search: String, sortPicker: String,
        cursor: String? = nil
    ) -> String? {
        guard let module = GreenfieldClient.modulePath(moduleId),
              ProductUIDocument.isValidRecordType(type),
              let moduleComponent = pathComponent(module),
              let typeComponent = pathComponent(type) else { return nil }
        var declared: QueryExtension?
        if let binding {
            switch queryExtension(of: binding) {
            case .none: break
            case .invalid: return nil
            case .valid(let parsed): declared = parsed
            }
        }
        var parameters: [(String, String)] = [
            ("limit", String(declared?.limit ?? 100)),
            ("recordState", state),
        ]
        if declared?.continueWatching != true {
            // A declared sort is the package's ordering (episodes in
            // episode order) and outranks the host sort picker; continue
            // watching is newest progress first, the server's to make.
            parameters.append(("sort", declared?.sort
                ?? (binding?["query"]?["sortParam"]?.string != nil ? sortPicker : "updatedAt")))
            parameters.append(("direction", declared?.direction ?? "desc"))
        }
        if let declared {
            guard let items = queryItems(declared, routeParams: routeParams) else { return nil }
            parameters += items
        }
        if let field = binding?["query"]?["membership"]?["field"]?.string,
           let param = binding?["query"]?["membership"]?["param"]?.string,
           let recordID = routeParams[param] {
            guard let data = try? JSONEncoder().encode(JSONValue.string(recordID)),
                  let json = String(data: data, encoding: .utf8) else { return nil }
            parameters.append(("contains.\(field)", json))
        }
        if binding?["query"]?["filterParam"]?.string == "folderId",
           let recordID = routeParams["folderId"] {
            parameters.append(("folder", recordID))
        }
        if !search.isEmpty { parameters.append(("q", search)) }
        if let cursor { parameters.append(("cursor", cursor)) }
        var encoded: [String] = []
        for (name, value) in parameters {
            guard let name = queryComponent(name), let value = queryComponent(value)
            else { return nil }
            encoded.append("\(name)=\(value)")
        }
        return "/v1/modules/\(moduleComponent)/records/\(typeComponent)?"
            + encoded.joined(separator: "&")
    }

    /// One record's detail path: a validated type, an encoded id, and
    /// only the media roles a governed binding declared.
    static func detailPath(
        moduleId: String, type: String, recordId: String, mediaRoles: [String] = []
    ) -> String? {
        guard let module = GreenfieldClient.modulePath(moduleId),
              ProductUIDocument.isValidRecordType(type),
              mediaRoles.count <= 4, mediaRoles.allSatisfy(isRole),
              let moduleComponent = pathComponent(module),
              let typeComponent = pathComponent(type),
              let recordComponent = pathComponent(recordId) else { return nil }
        let path = "/v1/modules/\(moduleComponent)/records/\(typeComponent)/\(recordComponent)"
        guard !mediaRoles.isEmpty else { return path }
        guard let roles = queryComponent(mediaRoles.joined(separator: ",")) else { return nil }
        return "\(path)?mediaRoles=\(roles)"
    }

    /// The viewer's own progress row for one governed binding. Every
    /// component is validated or encoded; the package named none of it.
    static func progressPath(
        moduleId: String, type: String, recordId: String, bindingId: String
    ) -> String? {
        guard let detail = detailPath(moduleId: moduleId, type: type, recordId: recordId),
              let bindingComponent = pathComponent(bindingId) else { return nil }
        return "\(detail)/media/\(bindingComponent)/progress"
    }

    // MARK: - Whole-frontend validation

    /// Every governed-media rule that needs the view or the artifact around
    /// a node. False refuses the frontend with `MPS-FRONTEND-MEDIA-001`.
    static func validate(raw: JSONValue, required: [String], optional: [String]) -> Bool {
        let declared = Set(required + optional)
        let governedArtifact = !declared.intersection(capabilities).isEmpty
        let routeParamNames = Set((raw["routes"]?.array ?? []).flatMap { route in
            (route["path"]?.string ?? "").split(separator: "/")
                .filter { $0.hasPrefix(":") }.map { String($0.dropFirst()) }
        })
        for action in raw["actions"]?.array ?? [] where action["mediaAttach"] != nil {
            guard attach(from: action) != nil else { return false }
        }
        for view in raw["views"]?.array ?? [] {
            let bindings = view["bindings"]?.array ?? []
            var byId: [String: JSONValue] = [:]
            var duplicated: Set<String> = []
            var extensions: [String: QueryExtension] = [:]
            for binding in bindings {
                let extensionParse = queryExtension(
                    of: binding, routeParamNames: routeParamNames
                )
                if case .invalid = extensionParse { return false }
                guard let id = binding["id"]?.string else {
                    // A governed load is cached by its binding; one with
                    // no id has no identity to cache under.
                    if case .valid = extensionParse { return false }
                    continue
                }
                if byId[id] != nil { duplicated.insert(id) }
                byId[id] = binding
                if case .valid(let parsed) = extensionParse { extensions[id] = parsed }
            }
            // A duplicated id is ambiguous, so no governed load may hide
            // behind one, node or not.
            guard duplicated.intersection(extensions.keys).isEmpty else { return false }
            var playbackCount = 0
            func walk(_ node: JSONValue, inTemplate: Bool, templateBinding: String?) -> Bool {
                let type = node["type"]?.string ?? ""
                if node["recordMedia"] != nil {
                    guard let parsed = ProductUIGovernedMedia.node(from: node),
                          declared.contains(parsed.capability),
                          // An optional capability declares its fallback,
                          // exactly; a required one refuses honestly on an
                          // older host instead of carrying one.
                          (node["fallback"] != nil) == optional.contains(parsed.capability),
                          !duplicated.contains(parsed.binding),
                          let binding = byId[parsed.binding],
                          ["record.query", "record.detail"].contains(binding["source"]?.string ?? ""),
                          let covered = extensions[parsed.binding]?.mediaRoles,
                          parsed.roles.allSatisfy(covered.contains)
                    else { return false }
                    // In a per-record template the row is the template
                    // binding's record, so a governed node there names
                    // that binding or nothing honest.
                    guard !inTemplate || templateBinding == parsed.binding else { return false }
                    if case .playback = parsed {
                        playbackCount += 1
                        // One player per view in v1, and never a per-record
                        // template, where one declaration would render a
                        // feed of players. A vertical episode feed is v2.
                        guard playbackCount <= 1, !inTemplate else { return false }
                    }
                } else if ["image", "media"].contains(type) {
                    // A governed capability with no governed object is not
                    // a softer node, in any artifact.
                    if let capability = node["capability"]?.string, capabilities.contains(capability) {
                        return false
                    }
                    // Governed media is never mixed with arbitrary
                    // fetching: a `url`, or a URL-shaped `valuePath` (the
                    // server validator's exact rule), is refused; verified
                    // package `resource` images stay legal, and the
                    // renderer never reads a record URL field in a
                    // governed artifact either way.
                    if governedArtifact, node["url"] != nil
                        || node["valuePath"]?.string.map(isURLShapedValuePath) == true {
                        return false
                    }
                }
                let isTemplate = ["recordList", "list"].contains(type)
                for child in node["children"]?.array ?? [] {
                    guard walk(
                        child, inTemplate: inTemplate || isTemplate,
                        templateBinding: isTemplate ? node["binding"]?.string : templateBinding
                    ) else { return false }
                }
                if let fallback = node["fallback"] {
                    guard walk(fallback, inTemplate: inTemplate, templateBinding: templateBinding)
                    else { return false }
                }
                return true
            }
            if let root = view["root"], !walk(root, inTemplate: false, templateBinding: nil) { return false }
            if case .object(let states)? = view["states"] {
                for state in states.values
                where !walk(state, inTemplate: false, templateBinding: nil) { return false }
            }
        }
        return true
    }

    /// The record fields the legacy host would fetch as a third-party URL.
    static func isURLShapedValuePath(_ valuePath: String) -> Bool {
        let leaf = valuePath.split(separator: ".").last.map(String.init) ?? ""
        return leaf.lowercased().hasSuffix("url") || valuePath.contains("://")
    }

    // MARK: - Server media DTO

    /// The governed `media` array on one record item: ids only, never a
    /// URL or filename. Entries that are not exactly usable — a non-UUID
    /// asset, an unsafe binding id, a role outside the vocabulary — are
    /// dropped, which renders the honest unavailable state rather than a
    /// request built from a guess. Kind and dimensions are the attachment
    /// row's, supplied by the server; nothing here is taken from the
    /// package.
    static func media(from item: JSONValue) -> [ProductUIRecordMedia] {
        (item["media"]?.array ?? []).compactMap { entry in
            guard let bindingId = entry["bindingId"]?.string,
                  matches(bindingId, "^[A-Za-z0-9_-]{1,128}$"),
                  let assetId = entry["assetId"]?.string, UUID(uuidString: assetId) != nil,
                  let role = entry["role"]?.string, isRole(role),
                  let kind = entry["kind"]?.string, !kind.isEmpty, kind.utf16.count <= 32
            else { return nil }
            func boundedInt(_ key: String, _ range: ClosedRange<Int>) -> Int? {
                guard let number = entry[key]?.number, number.isFinite,
                      number >= Double(range.lowerBound), number <= Double(range.upperBound)
                else { return nil }
                return Int(number)
            }
            let duration = entry["durationSeconds"]?.number
            var progress: ProductUIRecordMedia.Progress?
            if let declared = entry["progress"], declared != .null {
                if let position = declared["positionSeconds"]?.number,
                   position.isFinite, position >= 0,
                   let completed = declared["completed"]?.bool {
                    progress = ProductUIRecordMedia.Progress(
                        positionSeconds: position, completed: completed,
                        updatedAt: declared["updatedAt"]?.string ?? ""
                    )
                }
            }
            return ProductUIRecordMedia(
                bindingId: bindingId, assetId: assetId, role: role,
                order: boundedInt("order", 0...10_000) ?? 0, kind: kind,
                contentType: entry["contentType"]?.string,
                size: boundedInt("size", 0...2_000_000_000),
                width: boundedInt("width", 1...100_000),
                height: boundedInt("height", 1...100_000),
                durationSeconds: duration.flatMap { $0.isFinite && $0 > 0 ? $0 : nil },
                hasThumbnail: entry["hasThumbnail"]?.bool ?? false,
                hasPreview: entry["hasPreview"]?.bool ?? false,
                caption: entry["caption"]?.string.map { String($0.prefix(500)) },
                progress: progress
            )
        }
    }

    /// The one binding a role resolves to: the lowest declared order of the
    /// right kind. A missing or wrong-kind-only role is nil — the honest
    /// unavailable state, never another asset.
    static func resolve(
        role: String, kind: String, in media: [ProductUIRecordMedia]
    ) -> ProductUIRecordMedia? {
        media.filter { $0.role == role && $0.kind == kind }
            .min { ($0.order, $0.bindingId) < ($1.order, $1.bindingId) }
    }

    // MARK: - Progress

    /// A position the server will accept: never negative, never past a
    /// known duration plus its five-second grace.
    static func boundedPosition(_ seconds: Double, duration: Double?) -> Double {
        let position = seconds.isFinite ? max(0, seconds) : 0
        guard let duration, duration > 0 else { return position }
        return min(position, duration + 5)
    }

    /// Host coalescing for account progress: pause, seek end, disappear and
    /// the end itself always report a changed position; playing ticks
    /// report at most every ten seconds, and not at all for the first ten
    /// seconds of a fresh start. Progress is the viewer's data — no view
    /// counts, no analytics — so nothing here reports more than resuming
    /// needs.
    struct ProgressCoalescer: Equatable, Sendable {
        enum Event: Equatable, Sendable { case tick, pause, seekEnd, disappear, ended }

        private(set) var lastSentAt: Date?
        private(set) var lastPosition: Double?
        private(set) var lastCompleted = false

        init() {}

        mutating func shouldSend(
            position: Double, completed: Bool, event: Event, now: Date
        ) -> Bool {
            if event == .tick {
                if let lastSentAt {
                    guard now.timeIntervalSince(lastSentAt) >= 10 else { return false }
                } else {
                    guard position >= 10 else { return false }
                }
            }
            // The same answer twice is not news, whatever asked.
            if let lastPosition, abs(lastPosition - position) < 0.5, lastCompleted == completed {
                return false
            }
            lastSentAt = now
            lastPosition = position
            lastCompleted = completed
            return true
        }
    }
}

/// One governed media binding on a record, exactly as the server's DTO
/// supplied it. Ids only: the host builds every byte request from its
/// configured origin, so there is no URL here to leak, cache or trust.
struct ProductUIRecordMedia: Identifiable, Equatable, Sendable {
    struct Progress: Equatable, Sendable {
        let positionSeconds: Double
        let completed: Bool
        let updatedAt: String
    }

    let bindingId: String
    let assetId: String
    let role: String
    let order: Int
    let kind: String
    let contentType: String?
    let size: Int?
    let width: Int?
    let height: Int?
    let durationSeconds: Double?
    let hasThumbnail: Bool
    let hasPreview: Bool
    let caption: String?
    let progress: Progress?

    var id: String { bindingId }
}
