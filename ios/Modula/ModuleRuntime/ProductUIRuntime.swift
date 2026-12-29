import Foundation
import Observation

struct ProductUIRecord: Identifiable, Equatable, Sendable {
    var id: String
    var revision: Int
    var data: [String: JSONValue]
    var deleted: Bool
    var createdAt: String = ""
    var updatedAt: String = ""
    var deletedAt: String = ""
    /// The governed media bindings the server joined onto this record
    /// (ids only), empty when the binding asked for no roles. Never part
    /// of `data`: a package cannot write it and a form cannot send it.
    var media: [ProductUIRecordMedia] = []

    func fieldValue(_ path: String) -> JSONValue? {
        path.split(separator: ".").reduce(JSONValue.object(data) as JSONValue?) { value, key in value?[String(key)] }
    }

    func value(_ path: String) -> String {
        if path == "id" { return id }
        if path == "revision" { return String(revision) }
        if path == "createdAt" { return createdAt }
        if path == "updatedAt" { return updatedAt }
        if path == "deletedAt" { return deletedAt }
        if path == "plainTextProjection" {
            let projection = StructuredDocument.excerpt(from: data[path])
            return projection.isEmpty ? StructuredDocument.excerpt(from: data["document"]) : projection
        }
        if path == "document" { return StructuredDocument.excerpt(from: data[path], limit: 250_000) }
        let value = fieldValue(path)
        if path.hasSuffix("plainTextProjection") { return StructuredDocument.excerpt(from: value) }
        if path.hasSuffix("document") { return StructuredDocument.excerpt(from: value, limit: 250_000) }
        if let flag = value?.bool { return flag ? "Yes" : "No" }
        if let items = value?.array { return items.compactMap(\.string).joined(separator: ", ") }
        return value?.string ?? value?.number.map { String(Int($0)) } ?? ""
    }

    var searchText: String {
        [value("title"), StructuredDocument.excerpt(from: data["plainTextProjection"], limit: 20_000),
         StructuredDocument.excerpt(from: data["document"], limit: 20_000)].joined(separator: " ")
    }
}

struct ProductUIMediaAttachmentRequest: Equatable, Sendable {
    let recordType: String
    let recordId: String
    /// The governed attach v1 declaration, or nil for the legacy
    /// attachment-only path.
    var attach: ProductUIGovernedMedia.Attach? = nil
}

struct ProductUIMediaOpenRequest: Equatable, Sendable {
    let assetId: String
    let filename: String
}

struct ProductUIMediaDetachmentRequest: Equatable, Sendable {
    let recordType: String
    let recordId: String
    let bindingId: String
}

struct ProductUIShareRequest: Equatable, Sendable {
    let title: String
    let text: String
}

/// Host-owned records/actions for a declarative Product UI surface.
/// Offline reads come from the last verified cache; mutations queue with stable IDs.
@MainActor @Observable
final class ProductUIRuntime {
    let document: ProductUIDocument
    let session: ModuleSession
    var route: String
    private(set) var routeHistory: [String] = []
    var query: String = ""
    var sort: String = "updatedAt"
    var filter: String = ""
    var records: [String: [ProductUIRecord]] = [:]
    var selected: [String: ProductUIRecord] = [:]
    var drafts: [String: String] = [:]
    private var draftRoute: String?
    private var originalDrafts: [String: String] = [:]
    private var seededDraftRoute: String?
    var showsUnsavedChanges = false
    private var pendingNavigation: String?
    var pendingMutations: [ProductUIMutation] = []
    /// The account-backed write the host should send. Nil while idle.
    var serverMutation: ProductUIMutation?
    /// Records fetched for this account. Legacy lists keep their shared
    /// `type|recordState` key; a governed binding has its own
    /// `ProductUIGovernedMedia.cacheKey`, so two shelves of one type can
    /// never render each other's records.
    var serverRecords: [String: [ProductUIRecord]] = [:]
    var nextPageCursors: [String: String] = [:]
    var requestedNextPage: String?
    var loadingNextPage = false
    var viewState: String = "populated"
    var lastError: String?
    /// A completed action's literal success message, shown verbatim.
    /// Output values are never spliced into it.
    var lastMessage: String?
    var lastAction: String?
    var capabilityResults: [String: String] = [:]
    var online = true
    /// Increments when the frontend asks the host to choose a file.
    var filePickToken = 0
    var pendingMediaAttachment: ProductUIMediaAttachmentRequest?
    var pendingMediaOpen: ProductUIMediaOpenRequest?
    var pendingMediaDetachment: ProductUIMediaDetachmentRequest?
    /// The real fraction of the host upload in flight, nil while idle.
    var mediaUploadProgress: Double?
    /// Host-owned canvas projects, keyed by capability binding id. The
    /// project lives here — not in the module — so the canvas editor
    /// works offline and the module never holds editing state.
    var canvasStores: [String: CanvasProjectStore] = [:]
    /// Host-owned AI conversations, keyed by capability binding id.
    var conversations: [String: AiConversationStore] = [:]
    /// `ai.generate@1` provider availability, resolved by the host view
    /// when a view that needs it appears. `.unknown` until checked.
    var aiGenerateAvailability: AiGenerateAvailability = .unknown
    /// The resolved real model provider for `ai.generate@1`, if any.
    /// Never the deterministic fixture provider.
    var aiGenerateProvider: (any IntelligenceProvider)?
    /// The packaged Forge draft the host should submit. Nil while idle.
    var pendingCanvasDraft: CanvasDraftSubmission?
    /// The last submitted draft, shown in the canvas view.
    var canvasDraftResult: String?
    /// The account-backed share the host should present. Nil while idle.
    var pendingShare: ProductUIShareRequest?
    /// Settings values loaded for this installation, keyed by setting id.
    var settingsValues: [String: JSONValue] = [:]
    /// Setting defaults from the settings schema, used to type draft values on save.
    var settingsDefaults: [String: JSONValue] = [:]
    /// The account-backed settings write the host should send. Nil while idle.
    var pendingSettingsPatch: [String: JSONValue]?
    /// The governed function attempt the host should send. Nil while idle.
    /// Frozen at the tap — input, mutation id and context together — so a
    /// transport retry can never become a different attempt.
    var pendingFunctionInvoke: ProductUIFunctionInvokeRequest?
    /// True from the tap until the host has the server's answer, which is
    /// what makes a second tap impossible rather than merely unlikely.
    var functionInvokeInProgress = false
    /// Route the settings drafts were seeded for, so a fresh visit re-seeds new fields.
    private var seededSettingsRoute: String?
    var recordSource: ((String, String) -> [ProductUIRecord])?
    /// Host-supplied resolver for package resource bytes (B-D1). Nil when the
    /// session has no verified installed package (e.g. Studio previews), in
    /// which case resource-backed images render nothing.
    var resourceResolver: ((ProductUIResource) -> Data?)?
    private var resourceDataCache: [String: Data] = [:]

    /// The verified bytes for the resource an image/media node references,
    /// or nil when the node names no resource, the document declares no such
    /// resource, or the host cannot serve it from a verified package.
    func resourceImageData(for node: JSONValue) -> Data? {
        guard let id = node["resource"]?.string, let resource = document.resource(id: id) else { return nil }
        if let cached = resourceDataCache[id] { return cached }
        guard let data = resourceResolver?(resource) else { return nil }
        resourceDataCache[id] = data
        return data
    }

    /// The declared alt text for the resource a node references, if any.
    func resourceAlt(for node: JSONValue) -> String? {
        guard let id = node["resource"]?.string else { return nil }
        return document.resource(id: id)?.alt
    }
    var mutationHandler: ((ProductUIMutation) throws -> ProductUIRecord)?

    let studioData: StudioLocalData?

    init(document: ProductUIDocument, session: ModuleSession, initialPath: String?, studioPreview: Bool = false) {
        studioData = StudioLocalData.forSession(session, preview: studioPreview)
        self.document = document
        self.session = session
        self.route = initialPath?.isEmpty == false ? initialPath! : "/"
        // Inert rendering/editor features the frontend declares;
        // sensitive capabilities still need a ModulePolicy grant.
        ModuleCapabilityBroker.grantDeclaredInertUI(
            required: document.requiredCapabilities,
            optional: document.optionalCapabilities, session: session)
    }

    /// A binding or action without an explicit record type may fall back
    /// only when the activated release has exactly one collection. With
    /// several, picking the first would be a guess, and with none there
    /// is nothing honest to query or write.
    var fallbackRecordType: String? {
        guard let collections = session.manifest.collections, collections.count == 1 else { return nil }
        return collections.first
    }

    var currentView: JSONValue? {
        document.view(id: document.viewId(forRoute: route) ?? document.entry)
    }

    var routeParams: [String: String] { document.routeParameters(route) }

    func open(_ path: String) {
        let next = path.hasPrefix("/") ? path : "/\(path)"
        if next != route, hasUnsavedDraft {
            pendingNavigation = next
            showsUnsavedChanges = true
            return
        }
        if next != route { routeHistory.append(route) }
        route = next
        query = ""
        lastAction = "route.open"
        refresh()
    }

    func goBack() {
        if hasUnsavedDraft {
            pendingNavigation = routeHistory.last ?? "/"
            showsUnsavedChanges = true
            return
        }
        route = routeHistory.popLast() ?? "/"
        query = ""
        lastAction = "route.back"
        refresh()
    }

    var hasUnsavedDraft: Bool {
        draftRoute == route && currentView?["kind"]?.string == "form" && drafts != originalDrafts
    }

    func discardAndLeave() {
        guard let destination = pendingNavigation else { return }
        let wasBack = routeHistory.last == destination
        clearSavedDraft()
        pendingNavigation = nil
        showsUnsavedChanges = false
        if wasBack { route = routeHistory.popLast() ?? "/" }
        else {
            if destination != route { routeHistory.append(route) }
            route = destination
        }
        query = ""
        refresh()
    }

    func clearSavedDraft() {
        drafts = [:]
        originalDrafts = [:]
        draftRoute = nil
        seededDraftRoute = nil
        seededSettingsRoute = nil
    }

    func refresh() {
        guard let view = currentView else {
            viewState = "error"
            lastError = "This screen is not in the verified frontend."
            return
        }
        if view["kind"]?.string == "form", draftRoute != route {
            drafts = [:]
            originalDrafts = [:]
            draftRoute = route
            seededDraftRoute = nil
        } else if view["kind"]?.string != "form", draftRoute != nil {
            clearSavedDraft()
        }
        if seededSettingsRoute != route { seededSettingsRoute = nil }
        let bindings = view["bindings"]?.array ?? []
        var recordBindings = 0
        var emptyRecordBindings = 0
        var waitingForRecords = false
        for binding in bindings {
            guard let id = binding["id"]?.string else { continue }
            let source = binding["source"]?.string ?? ""
            if ["record.query", "record.detail", "record.revisions", "record.revision", "record.media"].contains(source) {
                recordBindings += 1
                let type = binding["recordType"]?.string
                    ?? (source == "record.query" ? fallbackRecordType : nil)
                    ?? id
                let state = binding["query"]?["recordState"]?.string ?? "active"
                let recordID = routeParams[binding["recordIdParam"]?.string ?? "id"] ?? ""
                let revision = routeParams[binding["revisionParam"]?.string ?? "revision"] ?? ""
                let hasCached: Bool
                switch source {
                case "record.revisions": hasCached = serverRecords["\(type)|revisions|\(recordID)"] != nil
                case "record.revision": hasCached = serverRecords["\(type)|revision|\(recordID)|\(revision)"] != nil
                case "record.media": hasCached = serverRecords["\(type)|media|\(recordID)"] != nil
                default:
                    if recordSource != nil {
                        hasCached = true
                    } else if let key = governedCacheKey(for: binding) {
                        // Its own answer or none: a shared list of the
                        // same type is not this binding's records.
                        hasCached = serverRecords[key] != nil
                    } else {
                        hasCached = serverRecords["\(type)|\(state)"] != nil
                            || serverRecords["\(type)|active"] != nil
                            || serverRecords["\(type)|deleted"] != nil
                    }
                }
                if !hasCached {
                    waitingForRecords = true
                    continue
                }
            }
            if source == "record.query" {
                let type = binding["recordType"]?.string ?? fallbackRecordType ?? id
                let state = binding["query"]?["recordState"]?.string ?? "active"
                let items = ProductUIRecords.visibleRecords(loadRecords(binding: binding, type: type, state: state, query: query), binding: binding, routeParams: routeParams)
                records[id] = items
                if items.isEmpty { emptyRecordBindings += 1 }
            } else if source == "record.detail" {
                let type = binding["recordType"]?.string ?? ""
                let param = binding["recordIdParam"]?.string ?? "id"
                let recordId = routeParams[param] ?? ""
                let item: ProductUIRecord?
                if recordSource == nil, let key = governedCacheKey(for: binding) {
                    // The detail load's own answer, media join and all —
                    // never a same-type list's copy of the record.
                    item = serverRecords[key]?.first(where: { $0.id == recordId })
                } else {
                    item = loadRecords(type: type, state: "active", query: "").first(where: { $0.id == recordId })
                        ?? loadRecords(type: type, state: "deleted", query: "").first(where: { $0.id == recordId })
                }
                if let item {
                    selected[id] = item
                    records[id] = [item]
                } else {
                    records[id] = []
                    selected[id] = nil
                    emptyRecordBindings += 1
                }
            } else if source == "record.revisions" || source == "record.revision" {
                let type = binding["recordType"]?.string ?? ""
                let recordID = routeParams[binding["recordIdParam"]?.string ?? "id"] ?? ""
                let revision = routeParams[binding["revisionParam"]?.string ?? "revision"] ?? ""
                let key = source == "record.revisions" ? "\(type)|revisions|\(recordID)" : "\(type)|revision|\(recordID)|\(revision)"
                let items = serverRecords[key] ?? []
                records[id] = items
                if source == "record.revision" { selected[id] = items.first }
                if items.isEmpty { emptyRecordBindings += 1 }
            } else if source == "record.media" {
                let type = binding["recordType"]?.string ?? ""
                let recordID = routeParams[binding["recordIdParam"]?.string ?? "id"] ?? ""
                let items = serverRecords["\(type)|media|\(recordID)"] ?? []
                records[id] = items
                if items.isEmpty { emptyRecordBindings += 1 }
            } else if source == "capability" {
                resolveCapabilityBinding(binding)
            }
        }
        if viewRequiresAiGenerate, case .unavailable = aiGenerateAvailability {
            // The chat view needs a model provider to render its
            // conversation. With none available the host says so instead
            // of showing a chat that cannot answer.
            viewState = "capabilityUnavailable"
        } else if waitingForRecords {
            viewState = "loading"
        } else if recordBindings > 0, emptyRecordBindings == recordBindings, view["kind"]?.string == "collection" {
            viewState = "empty"
        } else {
            viewState = "populated"
        }
        if !waitingForRecords {
            seedFormDrafts()
            seedSettingsDrafts()
        }
    }

    static func records(from value: JSONValue) -> [ProductUIRecord] {
        let items = value["items"]?.array ?? (value["record_id"]?.string != nil || value["recordId"]?.string != nil ? [value] : [])
        return items.compactMap { item in
            let id = item["record_id"]?.string ?? item["recordId"]?.string ?? item["id"]?.string
            guard let id, !id.isEmpty else { return nil }
            let revision = Int(item["revision"]?.number ?? 1)
            let data: [String: JSONValue]
            if case .object(let object) = item["data"] { data = object } else { data = [:] }
            return ProductUIRecord(
                id: id, revision: max(revision, 1), data: data,
                deleted: (item["deleted_at"]?.string ?? item["deletedAt"]?.string) != nil,
                createdAt: item["created_at"]?.string ?? item["createdAt"]?.string ?? "",
                updatedAt: item["updated_at"]?.string ?? item["updatedAt"]?.string ?? "",
                deletedAt: item["deleted_at"]?.string ?? item["deletedAt"]?.string ?? "",
                media: ProductUIGovernedMedia.media(from: item)
            )
        }
    }

    static func revisions(from value: JSONValue) -> [ProductUIRecord] {
        let items = value["revisions"]?.array ?? (value["revision"]?.number != nil ? [value] : [])
        return items.compactMap { item in
            guard let number = item["revision"]?.number, number >= 1 else { return nil }
            var data: [String: JSONValue] = [:]
            if case .object(let snapshot) = item["data"] { data["snapshot"] = .object(snapshot) }
            data["changeSource"] = item["operation"] ?? .string("")
            data["changedAt"] = item["changedAt"] ?? .string("")
            return ProductUIRecord(
                id: String(Int(number)), revision: Int(number), data: data,
                deleted: item["deleted"]?.bool == true,
                createdAt: item["changedAt"]?.string ?? "",
                updatedAt: item["changedAt"]?.string ?? ""
            )
        }
    }

    static func media(from value: JSONValue) -> [ProductUIRecord] {
        (value["bindings"]?.array ?? []).compactMap { item in
            guard let id = item["bindingId"]?.string, !id.isEmpty,
                  case .object(let data) = item else { return nil }
            return ProductUIRecord(
                id: id, revision: 1, data: data, deleted: false,
                createdAt: item["createdAt"]?.string ?? "",
                updatedAt: item["createdAt"]?.string ?? ""
            )
        }
    }

    func perform(actionId: String, record: ProductUIRecord? = nil) {
        guard session.isValid else { return }
        lastError = nil
        lastMessage = nil
        lastAction = actionId
        guard let action = document.action(id: actionId) else {
            lastError = "Unknown action \(actionId)."
            viewState = "error"
            return
        }
        let family = action["family"]?.string ?? ""
        // The invoke families carry no host capability in v1 (a legacy
        // action smuggling one is already disabled), so the capability
        // gate below must not turn their plain refusal into a whole
        // capability-unavailable screen.
        if !["function.invoke", "service.invoke", "extension.invoke", "module.invoke"].contains(family),
           let capability = action["capability"]?.string,
           !session.grantedCapabilities.contains(capability)
            && !ModuleCapabilityBroker.hostSupports(capability) {
            if document.optionalCapabilities.contains(capability) {
                capabilityResults[capability] = "CAPABILITY_UNAVAILABLE"
                lastError = "This feature is unavailable on this device."
                return
            }
            viewState = "capabilityUnavailable"
            lastError = "This screen needs a newer version of modula."
            return
        }
        // Old Studio builds shared one Save button on /new and /…/:id/edit.
        // On the edit route use that form's selected record, never a stale
        // detail selection or a duplicate create when the record disappeared.
        if studioData != nil, family == "record.create", actionId == "createRecord",
           currentView?["id"]?.string == "editor", route.hasSuffix("/edit"),
           let type = action["recordType"]?.string, let id = routeParams["\(type)Id"] {
            guard let item = selected["itemForm"], item.id == id,
                  let update = document.action(id: "updateRecord"),
                  update["family"]?.string == "record.update", update["recordType"]?.string == type else {
                lastError = "Reopen the record before saving changes."
                return
            }
            mutate(kind: "record.update", action: update, actionId: "updateRecord", record: item)
            return
        }
        let target = record ?? boundRecord(action)
        switch family {
        case "route.open":
            var path = action["route"]?.string ?? "/"
            let recordParam = action["recordParam"]?.string
            let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#"))
            for (key, value) in routeParams where record == nil || key != recordParam {
                path = path.replacingOccurrences(of: ":\(key)", with: value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value)
            }
            if let record {
                let encodedID = record.id.addingPercentEncoding(withAllowedCharacters: allowed) ?? record.id
                if let recordParam {
                    path = path.replacingOccurrences(of: ":\(recordParam)", with: encodedID)
                } else {
                    let unresolved = path.split(separator: "/").filter { $0.hasPrefix(":") }
                    if unresolved.count == 1 {
                        path = path.replacingOccurrences(of: String(unresolved[0]), with: encodedID)
                    }
                }
                let type = action["recordType"]?.string
                if let type, path.contains(":\(type)Id") {
                    path = path.replacingOccurrences(of: ":\(type)Id", with: encodedID)
                }
            }
            open(path)
        case "record.create", "record.update", "record.toggle", "record.delete", "record.restore", "record.purge":
            mutate(kind: family, action: action, actionId: actionId, record: target)
        case "record.query":
            refresh()
        case "dismiss":
            goBack()
        case "capability.invoke":
            let capability = action["capability"]?.string ?? ""
            if capability == "ui.canvas@1" {
                performCanvasInvoke(action: action)
                return
            }
            if capability == "ai.generate@1" {
                performAiGenerate(action: action)
                return
            }
            let result = ModuleCapabilityBroker.invoke(
                capability, session: session, localOnly: action["localOnly"]?.bool == true
            )
            capabilityResults[capability] = result
            if ModuleCapabilityBroker.canonical(capability) == "mediaPicker", result == "ok" {
                filePickToken += 1
            } else if result != "ok" {
                // `lastAction` is the editor's external command: a denied or
                // unavailable invoke must not still dispatch it.
                lastAction = nil
                lastError = result == "PERMISSION_DENIED"
                    ? "This module does not have permission for that feature."
                    : "This feature is unavailable on this device."
            }
        case "media.attach":
            guard online else {
                lastError = "Reconnect to attach a file. Your record is unchanged."
                return
            }
            // A governed attach action carries no recordIdBinding (the
            // contract's closed keys), so a screen-level button resolves
            // to the open detail record of its declared type.
            let detailRecord = currentView?["bindings"]?.array?.compactMap { binding -> ProductUIRecord? in
                guard binding["source"]?.string == "record.detail",
                      binding["recordType"]?.string == action["recordType"]?.string,
                      let id = binding["id"]?.string else { return nil }
                return selected[id]
            }.first
            guard let record = target ?? detailRecord,
                  let recordType = action["recordType"]?.string,
                  recordType.range(of: "^[a-z][a-z0-9-]{0,63}$", options: .regularExpression) != nil else {
                lastError = "Open the record again, then attach the file."
                return
            }
            // A governed attach was validated whole at parse; re-parsed
            // here so the request the host acts on is the contract shape,
            // never the raw JSON.
            var attach: ProductUIGovernedMedia.Attach?
            if action["mediaAttach"] != nil {
                guard let parsed = ProductUIGovernedMedia.attach(from: action) else {
                    lastError = "This upload is not available on this host."
                    return
                }
                attach = parsed
            }
            pendingMediaAttachment = ProductUIMediaAttachmentRequest(
                recordType: recordType, recordId: record.id,
                attach: attach
            )
            filePickToken += 1
        case "media.open":
            guard let target, let assetId = target.data["assetId"]?.string else {
                lastError = "This file is unavailable."
                return
            }
            pendingMediaOpen = ProductUIMediaOpenRequest(
                assetId: assetId, filename: target.data["filename"]?.string ?? "Attachment"
            )
        case "media.detach":
            guard let target,
                  let recordType = action["recordType"]?.string,
                  let owner = boundRecord(action),
                  action["confirm"]?.bool == true else {
                lastError = "Open the record again, then remove the attachment."
                return
            }
            pendingMediaDetachment = ProductUIMediaDetachmentRequest(
                recordType: recordType, recordId: owner.id, bindingId: target.id
            )
        case "function.invoke":
            performFunctionInvoke(actionId: actionId, record: record)
        case "share":
            lastAction = family
            guard let record = target else {
                lastError = "Open the record again, then share it."
                return
            }
            let title = record.value("title")
            let body = record.value("plainTextProjection")
            guard !title.isEmpty || !body.isEmpty else {
                lastError = "There is nothing to share yet."
                return
            }
            pendingShare = ProductUIShareRequest(title: title, text: body)
        case "settings.update":
            lastAction = family
            guard online || studioData != nil else {
                lastError = "Reconnect to save these settings."
                return
            }
            let fields = ProductUIRecords.fieldNodes(in: currentView)
            let values = ProductUIRecords.settingsPatch(
                drafts: drafts,
                fieldIds: fields.compactMap { $0["id"]?.string },
                defaults: settingsDefaults
            )
            guard !values.isEmpty else {
                lastError = "Nothing to save."
                return
            }
            if let studioData {
                do {
                    try validateLocalSession()
                    try studioData.saveSettings(values)
                    settingsValues.merge(values) { _, value in value }
                    clearSavedDraft()
                    refresh()
                    lastMessage = "Settings saved locally."
                } catch { lastError = error.localizedDescription }
                return
            }
            pendingSettingsPatch = values
        case "service.invoke", "extension.invoke", "module.invoke":
            // Not covered by function.invoke v1, and no host executor runs
            // them: the button is disabled, and a programmatic call says so
            // plainly instead of queueing a mutation nothing would ever send.
            lastAction = family
            lastError = "This kind of module action is not available on this host yet."
        default:
            lastError = "Unsupported action family \(family)."
        }
    }

    // MARK: - Governed function.invoke v1

    /// Whether a button for this action may be tapped at all. A
    /// `function.invoke` action is available only when its nested contract
    /// parsed exactly and no attempt is already running; the service,
    /// extension and module invoke families have no host executor and stay
    /// gated. `capability.invoke` keeps its real broker, canvas and AI
    /// paths — this contract neither enables nor disables it.
    func isActionAvailable(_ actionId: String?) -> Bool {
        guard let actionId, let action = document.action(id: actionId) else { return false }
        switch action["family"]?.string ?? "" {
        case "function.invoke":
            return document.functionInvokes[actionId] != nil && !functionInvokeInProgress
        case "service.invoke", "extension.invoke", "module.invoke":
            return false
        default:
            return true
        }
    }

    /// The one record this screen is a detail of, when it declares exactly
    /// one detail binding. Several would make `recordId` a guess.
    private var detailRecord: ProductUIRecord? {
        let bindings = (currentView?["bindings"]?.array ?? []).filter {
            $0["source"]?.string == "record.detail"
        }
        guard bindings.count == 1, let id = bindings[0]["id"]?.string else { return nil }
        return selected[id]
    }

    /// Freezes one governed attempt for the host view to send. The mutation
    /// id is generated for every attempt, mutating or not — the installed
    /// release's declaration is the only authority on that, so the frontend
    /// and the server can never disagree — and it is also the value of an
    /// `idempotencyKey` binding. Offline, nothing is queued: a function
    /// call the server never saw must not pretend to be saved work.
    private func performFunctionInvoke(actionId: String, record: ProductUIRecord?) {
        guard let invoke = document.functionInvokes[actionId] else {
            lastError = "This module function is not available on this host."
            return
        }
        guard !functionInvokeInProgress else { return }
        guard online else {
            lastError = "Reconnect to run this. Nothing was queued."
            return
        }
        let mutationId = UUID().uuidString
        let recordId = (record ?? detailRecord)?.id
        switch ProductUIFunctionInvokeContract.assembleInput(
            invoke, moduleId: document.productId, drafts: drafts, recordId: recordId,
            routeParams: routeParams, mutationId: mutationId,
            localDate: ProductUIFunctionInvokeContract.localDate()
        ) {
        case .failure(let failure):
            lastError = failure.message
        case .success(let input):
            functionInvokeInProgress = true
            pendingFunctionInvoke = ProductUIFunctionInvokeRequest(
                actionId: actionId, invoke: invoke, mutationId: mutationId, input: input,
                recordId: recordId, routeParams: routeParams
            )
        }
    }

    // MARK: - Host capabilities (ui.canvas@1, ai.generate@1)

    /// Whether the open view declares an `ai.generate@1` capability
    /// binding. The chat view needs a model provider to render; other
    /// views do not.
    private var viewRequiresAiGenerate: Bool {
        currentView?["bindings"]?.array?.contains {
            $0["source"]?.string == "capability" && $0["capability"]?.string == "ai.generate@1"
        } == true
    }

    func canvasStore(for bindingId: String) -> CanvasProjectStore {
        if let store = canvasStores[bindingId] { return store }
        let store = CanvasProjectStore()
        canvasStores[bindingId] = store
        return store
    }

    func conversationStore(for bindingId: String) -> AiConversationStore {
        if let store = conversations[bindingId] { return store }
        let store = AiConversationStore()
        conversations[bindingId] = store
        return store
    }

    /// The open view's `ui.canvas@1` binding id, if it declares one.
    func canvasBindingId() -> String? {
        currentView?["bindings"]?.array?.first {
            $0["source"]?.string == "capability" && $0["capability"]?.string == "ui.canvas@1"
        }?["id"]?.string
    }

    /// Resolve a capability binding into records + a selected record, so
    /// the product's declarative nodes read host-owned state through the
    /// same `bindingRecords` / `boundText` paths as record bindings.
    private func resolveCapabilityBinding(_ binding: JSONValue) {
        guard let id = binding["id"]?.string,
              let capability = binding["capability"]?.string else { return }
        switch capability {
        case "ui.canvas@1":
            let store = canvasStore(for: id)
            store.catalogue = canvasCatalogue()
            records[id] = store.blockRecords()
            selected[id] = store.projectRecord(id: id)
        case "ai.generate@1":
            let conversation = conversationStore(for: id)
            applyAiAvailability(to: conversation)
            records[id] = conversation.messageRecords()
            selected[id] = conversation.metaRecord(id: id)
        default:
            break
        }
    }

    /// The palette catalogue from the open view's canvas node children:
    /// each palette row contributes a kind (from its `addBlock` action's
    /// `input.defaults`), a label and a description (from its Text
    /// children). The host never invents catalogue entries.
    func canvasCatalogue() -> [CanvasBlockKind] {
        guard let view = currentView else { return [] }
        var canvas: JSONValue?
        func walk(_ node: JSONValue) {
            if canvas != nil { return }
            if node["type"]?.string == "canvas" { canvas = node; return }
            node["children"]?.array?.forEach(walk)
        }
        if let root = view["root"] { walk(root) } else { walk(view) }
        guard let canvas else { return [] }
        return (canvas["children"]?.array ?? []).compactMap { row in
            guard let actionId = row["action"]?.string,
                  let action = document.action(id: actionId),
                  action["family"]?.string == "capability.invoke",
                  action["capability"]?.string == "ui.canvas@1",
                  action["input"]?["defaults"]?["operation"]?.string == "addBlock",
                  let kind = action["input"]?["defaults"]?["kind"]?.string,
                  !kind.isEmpty else { return nil }
            let texts = row["children"]?.array ?? []
            let label = texts.first.map { boundText($0) } ?? kind
            let description = texts.dropFirst().first.map { boundText($0) } ?? ""
            let types = action["input"]?["defaults"]?["types"]?.array?.compactMap { $0.string } ?? []
            return CanvasBlockKind(kind: kind, label: label, description: description, types: types)
        }
    }

    private func applyAiAvailability(to conversation: AiConversationStore) {
        switch aiGenerateAvailability {
        case .unknown:
            conversation.providerId = ""
            conversation.providerLabel = "Checking for a model provider…"
        case .available(let providerID, let providerLabel):
            conversation.providerId = providerID
            conversation.providerLabel = providerLabel
        case .unavailable(let reason):
            conversation.providerId = ""
            conversation.providerLabel = "AI unavailable — \(reason)"
        }
    }

    /// Resolve the `ai.generate@1` provider from the host's intelligence
    /// registry, then refresh so the conversation meta and the view state
    /// pick up the result. Called by the host view when a view appears.
    func refreshAiCapabilities(intelligence: ModulaIntelligence) async {
        let providers = await intelligence.providers.providers(capableOf: .generate)
        let availability = await AiGenerateService().resolve(from: providers)
        aiGenerateAvailability = availability
        if case .available(let providerID, _) = availability {
            aiGenerateProvider = providers.first { $0.id == providerID }
        } else {
            aiGenerateProvider = nil
        }
        refresh()
    }

    /// Draft values for a form binding, keyed by field id. The form node
    /// carries the binding; its descendant Field nodes carry the ids.
    func formValues(_ bindingId: String?) -> [String: String] {
        guard let bindingId, let view = currentView else { return [:] }
        var form: JSONValue?
        func walk(_ node: JSONValue) {
            if form != nil { return }
            if node["binding"]?.string == bindingId { form = node; return }
            node["children"]?.array?.forEach(walk)
        }
        if let root = view["root"] { walk(root) } else { walk(view) }
        guard let form else { return [:] }
        var values: [String: String] = [:]
        for field in ProductUIRecords.fieldNodes(in: form) {
            if let id = field["id"]?.string { values[id] = drafts[id] ?? "" }
        }
        return values
    }

    /// `capability.invoke` for `ui.canvas@1`: `addBlock` appends a block
    /// from the palette; `submitDraft` validates the project and hands
    /// the packaged draft to the host view for the Forge submit.
    private func performCanvasInvoke(action: JSONValue) {
        let defaults = action["input"]?["defaults"]
        let operation = defaults?["operation"]?.string ?? ""
        guard let bindingId = canvasBindingId() else {
            lastError = "This screen has no canvas to edit."
            return
        }
        let store = canvasStore(for: bindingId)
        switch operation {
        case "addBlock":
            guard let kind = defaults?["kind"]?.string, !kind.isEmpty else {
                lastError = "That block cannot be added to this project."
                return
            }
            var props: [String: String] = [:]
            if case .object(let object) = defaults?["props"] {
                for (key, value) in object {
                    if let string = value.string { props[key] = string }
                    else if let number = value.number { props[key] = String(number) }
                    else if let bool = value.bool { props[key] = bool ? "true" : "false" }
                }
            }
            guard store.addBlock(kind: kind, props: props) else {
                lastError = "That block cannot be added to this project."
                return
            }
            capabilityResults["ui.canvas@1"] = "ok"
            refresh()
        case "submitDraft":
            let errors = store.validationErrors()
            guard errors.isEmpty else {
                lastError = errors.joined(separator: " ")
                return
            }
            pendingCanvasDraft = CanvasDraftSubmission(
                idempotencyKey: UUID().uuidString,
                body: store.draftBody()
            )
            capabilityResults["ui.canvas@1"] = "ok"
        default:
            lastError = "Unsupported canvas operation \(operation)."
        }
    }

    /// `capability.invoke` for `ai.generate@1`: read the prompt from the
    /// action's `inputBinding` form, append it to the conversation, and
    /// generate a plan from the model provider. The plan lands on the
    /// canvas binding named by `input.defaults.canvasBinding`.
    private func performAiGenerate(action: JSONValue) {
        let defaults = action["input"]?["defaults"]
        guard defaults?["operation"]?.string == "generate" else {
            lastError = "Unsupported AI operation."
            return
        }
        let values = formValues(action["inputBinding"]?.string)
        let prompt = values.values.first {
            !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !prompt.isEmpty else {
            lastError = "Describe what you want to build first."
            return
        }
        guard let canvasBinding = defaults?["canvasBinding"]?.string,
              !canvasBinding.isEmpty else {
            lastError = "This chat has no canvas to build on."
            return
        }
        guard let provider = aiGenerateProvider else {
            if case .unavailable(let reason) = aiGenerateAvailability {
                lastError = "AI unavailable — \(reason)"
            } else {
                lastError = "Checking for a model provider — try again in a moment."
            }
            return
        }
        let store = canvasStore(for: canvasBinding)
        guard let conversationBinding = currentView?["bindings"]?.array?.first(where: {
            $0["source"]?.string == "capability" && $0["capability"]?.string == "ai.generate@1"
        })?["id"]?.string else {
            lastError = "This chat has no conversation to write to."
            return
        }
        let conversation = conversationStore(for: conversationBinding)
        conversation.appendUser(prompt)
        conversation.setPending(true)
        for key in values.keys { drafts[key] = "" }
        capabilityResults["ai.generate@1"] = "ok"
        refresh()
        Task {
            do {
                let plan = try await AiGenerateService().generate(
                    prompt: prompt,
                    contributionType: store.project.contributionType,
                    existingBlocks: store.project.blocks,
                    catalogue: store.catalogue,
                    provider: provider
                )
                let added = store.applyPlan(plan)
                conversation.appendAssistant(plan.summary)
                if added == 0 {
                    conversation.appendAssistant("No blocks were added — refine the description and try again.")
                }
                conversation.setPending(false)
                lastError = nil
                refresh()
            } catch is CancellationError {
                conversation.setPending(false)
                refresh()
            } catch {
                conversation.setPending(false)
                conversation.appendAssistant("That did not work: \(error.localizedDescription)")
                refresh()
            }
        }
    }

    // MARK: - Canvas host operations

    /// Called by the canvas editor view for move/remove/select/property
    /// edits. These are host UI inside the surface, not product actions,
    /// so they run here instead of through `perform`.
    func canvasSelectBlock(bindingId: String, blockId: String?) {
        canvasStore(for: bindingId).selectBlock(id: blockId)
        refresh()
    }

    func canvasMoveBlock(bindingId: String, blockId: String, direction: CanvasMoveDirection) {
        canvasStore(for: bindingId).moveBlock(id: blockId, direction: direction)
        refresh()
    }

    func canvasRemoveBlock(bindingId: String, blockId: String) {
        canvasStore(for: bindingId).removeBlock(id: blockId)
        refresh()
    }

    func canvasUpdateBlock(bindingId: String, blockId: String, label: String?, props: [String: String]) {
        canvasStore(for: bindingId).updateBlock(id: blockId, label: label, props: props)
        refresh()
    }

    func canvasRemoveBlockProp(bindingId: String, blockId: String, key: String) {
        canvasStore(for: bindingId).removeBlockProp(id: blockId, key: key)
        refresh()
    }

    func canvasUpdateIdentity(bindingId: String, field: String, value: String) {
        canvasStore(for: bindingId).updateIdentity(field: field, value: value)
        refresh()
    }

    func canvasSetType(bindingId: String, type: String) {
        canvasStore(for: bindingId).setContributionType(type)
        refresh()
    }

    func bindingRecords(_ id: String?) -> [ProductUIRecord] {
        guard let id else { return [] }
        var items = records[id] ?? []
        if !query.isEmpty {
            items = items.filter { record in
                record.searchText.localizedCaseInsensitiveContains(query)
            }
        }
        if filter == "done" || filter == "complete" {
            items = items.filter { ["done", "complete", "completed"].contains($0.value("status")) }
        } else if filter == "open" {
            items = items.filter { $0.value("status") != "done" && $0.value("status") != "complete" && $0.value("status") != "completed" }
        }
        switch sort {
        case "title": items.sort { $0.value("title") < $1.value("title") }
        case "createdAt": items.sort { $0.value("createdAt") > $1.value("createdAt") }
        default: break
        }
        return items
    }

    func availableRecords(type: String) -> [ProductUIRecord] {
        serverRecords["\(type)|active"] ?? records[type] ?? []
    }

    func boundText(_ node: JSONValue) -> String {
        if let literal = node["text"]?.string { return literal }
        if let title = node["title"]?.string { return title }
        if let binding = node["binding"]?.string, let path = node["valuePath"]?.string {
            if let selected = selected[binding] { return selected.value(path) }
            return bindingRecords(binding).first?.value(path) ?? ""
        }
        return ""
    }

    /// A governed binding's own cache key in the open view and route, or
    /// nil for a legacy binding on its shared key.
    func governedCacheKey(for binding: JSONValue) -> String? {
        ProductUIGovernedMedia.governedCacheKey(
            binding: binding, viewId: currentView?["id"]?.string ?? "", route: route
        )
    }

    private func loadRecords(type: String, state: String = "active", query: String) -> [ProductUIRecord] {
        if let recordSource { return recordSource(type, query) }
        return serverRecords["\(type)|\(state)"] ?? []
    }

    private func loadRecords(
        binding: JSONValue, type: String, state: String, query: String
    ) -> [ProductUIRecord] {
        if let recordSource { return recordSource(type, query) }
        if let key = governedCacheKey(for: binding) { return serverRecords[key] ?? [] }
        return serverRecords["\(type)|\(state)"] ?? []
    }

    private func boundRecord(_ action: JSONValue) -> ProductUIRecord? {
        guard let bindingId = action["recordIdBinding"]?.string else { return nil }
        if let selected = selected[bindingId] { return selected }
        let declared = currentView?["bindings"]?.array?.first {
            $0["id"]?.string == bindingId && $0["source"]?.string == "record.detail"
        }
        let type = action["recordType"]?.string ?? declared?["recordType"]?.string ?? ""
        let param = declared?["recordIdParam"]?.string ?? "id"
        let recordId = routeParams[param] ?? ""
        guard !recordId.isEmpty else { return nil }
        return loadRecords(type: type, state: "active", query: "").first { $0.id == recordId }
            ?? loadRecords(type: type, state: "deleted", query: "").first { $0.id == recordId }
    }

    /// Fills a form from the open record. Field ids come from the module, not from this host.
    private func seedFormDrafts() {
        guard currentView?["kind"]?.string == "form" else { return }
        let record = currentView?["bindings"]?.array?.compactMap { binding -> ProductUIRecord? in
            guard binding["source"]?.string == "record.detail", let id = binding["id"]?.string else { return nil }
            return selected[id]
        }.first
        guard let record else { return }
        for field in ProductUIRecords.fieldNodes(in: currentView) {
            guard let id = field["id"]?.string, drafts[id] == nil else { continue }
            switch field["type"]?.string ?? "text" {
            case "boolean":
                if case .bool(let value) = record.data[id] { drafts[id] = value ? "true" : "false" }
            case "richText":
                if let document = record.data[id],
                   JSONSerialization.isValidJSONObject(document.foundation),
                   let data = try? JSONSerialization.data(withJSONObject: document.foundation, options: [.sortedKeys]),
                   let encoded = String(data: data, encoding: .utf8) {
                    drafts[id] = encoded
                } else if let legacy = record.data[id]?.string, !legacy.isEmpty {
                    drafts[id] = legacy
                } else if record.data[id] == nil {
                    let projection = record.value("plainTextProjection")
                    if !projection.isEmpty { drafts[id] = projection }
                }
            case "tags":
                if case .array(let items) = record.data[id] {
                    let joined = items.compactMap(\.string).joined(separator: ", ")
                    if !joined.isEmpty { drafts[id] = joined }
                }
            case "recordReference":
                if case .object(let object) = record.data[id],
                   let recordId = object["record"]?["recordId"]?.string {
                    drafts[id] = recordId
                } else {
                    let text = record.value(id)
                    if !text.isEmpty { drafts[id] = text }
                }
            default:
                let text = record.value(id)
                if !text.isEmpty { drafts[id] = text }
            }
        }
        if seededDraftRoute != route {
            originalDrafts = drafts
            seededDraftRoute = route
        }
    }

    /// Fills a settings view from the loaded installation settings. Drafts the user
    /// already changed are never overwritten; a fresh visit seeds new fields.
    func seedSettingsDrafts() {
        guard currentView?["kind"]?.string == "settings", seededSettingsRoute != route else { return }
        guard !settingsValues.isEmpty || !settingsDefaults.isEmpty else { return }
        seededSettingsRoute = route
        for field in ProductUIRecords.fieldNodes(in: currentView) {
            guard let id = field["id"]?.string, drafts[id] == nil else { continue }
            if let value = settingsValues[id] ?? settingsDefaults[id] {
                switch value {
                case .bool(let bool): drafts[id] = bool ? "true" : "false"
                case .number(let number):
                    drafts[id] = number.truncatingRemainder(dividingBy: 1) == 0 ? String(Int(number)) : String(number)
                case .string(let text): drafts[id] = text
                default: break
                }
            }
        }
    }

    private func mutate(kind: String, action: JSONValue, actionId: String, record: ProductUIRecord?) {
        guard let type = action["recordType"]?.string ?? fallbackRecordType else {
            lastError = "This module did not say which records to change, so nothing was saved."
            viewState = "error"
            return
        }
        var payload = drafts
        if let sourceParam = action["sourceRevisionParam"]?.string,
           let sourceRevision = routeParams[sourceParam] {
            payload["sourceRevision"] = sourceRevision
        }
        let mutation = ProductUIMutation(
            id: UUID().uuidString, actionId: actionId, family: kind, recordType: type, recordId: record?.id,
            expectedRevision: record?.revision, payload: payload, queuedOffline: !online
        )
        if let studioData {
            do {
                try validateLocalSession()
                let request = try ProductUIRecords.prepare(
                    moduleId: document.productId, mutation: mutation, action: action,
                    fields: ProductUIRecords.fieldNodes(in: currentView), existing: record
                ).get()
                try studioData.apply(type: type, family: kind, id: record?.id,
                                     revision: record?.revision, body: request.body)
                clearSavedDraft()
                if kind == "record.update" || kind == "record.delete" { goBack() }
                else if kind == "record.create" { open("/") }
                reloadStudioData()
            } catch let error as ProductUIWriteError {
                lastError = error.message
            } catch {
                lastError = error.localizedDescription
            }
            return
        }
        if let mutationHandler {
            pendingMutations.append(mutation)
            do {
                let saved = try mutationHandler(mutation)
                upsert(saved, type: type)
            } catch {
                lastError = error.localizedDescription
                viewState = "error"
            }
            refresh()
            return
        }
        if !online {
            pendingMutations.append(mutation)
            lastError = "You're offline. Reconnect to save this to your account."
            return
        }
        guard serverMutation == nil else { return }
        if kind != "record.create", record == nil {
            lastError = "Open the record again, then try."
            return
        }
        serverMutation = mutation
    }

    /// Local projects never fall through to a cloud collection, including on failure.
    func reloadStudioData() {
        guard let studioData else { return }
        do {
            try validateLocalSession()
            var loaded: [String: [ProductUIRecord]] = [:]
            for type in document.declaredRecordTypes {
                let rows = try studioData.rows(type: type).map {
                    ProductUIRecord(id: $0.id, revision: $0.revision, data: $0.data,
                                    deleted: $0.deletedAt != nil, createdAt: $0.createdAt,
                                    updatedAt: $0.updatedAt, deletedAt: $0.deletedAt ?? "")
                }
                loaded["\(type)|active"] = rows.filter { !$0.deleted }
                loaded["\(type)|deleted"] = rows.filter(\.deleted)
            }
            if currentView?["kind"]?.string == "settings" {
                settingsDefaults = [:]
                for field in ProductUIRecords.fieldNodes(in: currentView) where field["type"]?.string == "boolean" {
                    if let id = field["id"]?.string { settingsDefaults[id] = .bool(false) }
                }
                settingsValues = try studioData.settings()
            }
            serverRecords = loaded
            refresh()
        } catch {
            serverRecords = [:]
            records = [:]
            selected = [:]
            settingsValues = [:]
            viewState = "error"
            lastError = error.localizedDescription
        }
    }

    private func validateLocalSession() throws {
        guard session.isValid, session.state == .ready, session.expiresAt > Date(),
              session.manifest.id == document.productId, session.manifest.version == document.releaseVersion
        else { throw StudioLocalData.Failure.access }
        if let release = session.cachedRelease {
            guard release.accountID == session.accountID, release.slot == .active,
                  release.moduleId == document.productId, release.version == document.releaseVersion,
                  release.frontendSha256 == document.sha256, release.descriptor == nil,
                  release.releaseId == "local:\(release.moduleId)@\(release.version)"
            else { throw StudioLocalData.Failure.access }
        }
    }

    private func upsert(_ record: ProductUIRecord, type: String) {
        var items = records[type] ?? []
        if let index = items.firstIndex(where: { $0.id == record.id }) {
            items[index] = record
        } else {
            items.insert(record, at: 0)
        }
        records[type] = items
        selected[type] = record
    }
}

struct ProductUIMutation: Equatable, Identifiable, Sendable {
    var id: String
    var actionId: String
    var family: String
    var recordType: String
    var recordId: String?
    var expectedRevision: Int?
    var payload: [String: String]
    var queuedOffline: Bool
}

struct ProductUIWriteRequest: Equatable, Sendable {
    var method: String
    var path: String
    var body: JSONValue
}

struct ProductUIWriteError: Error, Equatable, Sendable {
    let message: String
}

enum ProductUIRecords {
    /// Turns a form mutation into the account-scoped records request. The host never invents a saved record.
    static func prepare(moduleId: String, mutation: ProductUIMutation, action: JSONValue, fields: [JSONValue], existing: ProductUIRecord?) -> Result<ProductUIWriteRequest, ProductUIWriteError> {
        guard let modulePath = GreenfieldClient.modulePath(moduleId),
              mutation.recordType.range(of: "^[a-z][a-z0-9-]{0,63}$", options: .regularExpression) != nil else {
            return .failure(ProductUIWriteError(message: "This record could not be saved."))
        }
        let collection = mutation.recordType
        let base = "/v1/modules/\(modulePath)/records/\(collection)"
        let mutationId = mutation.id.replacingOccurrences(of: "[^A-Za-z0-9._:-]", with: "-", options: .regularExpression)
        switch mutation.family {
        case "record.create":
            if let error = invalidDocumentDraft(mutation, fields: fields) { return .failure(error) }
            let data = recordData(moduleId: moduleId, mutation: mutation, action: action, fields: fields, existing: nil, includeDefaults: true)
            if let message = missingRequiredFields(data, fields: fields, creating: true) {
                return .failure(ProductUIWriteError(message: message))
            }
            return .success(ProductUIWriteRequest(method: "POST", path: base, body: .object([
                "mutationId": .string(mutationId),
                "data": .object(data),
            ])))
        case "record.update":
            guard let recordId = mutation.recordId, let revision = mutation.expectedRevision, revision >= 1 else {
                return .failure(ProductUIWriteError(message: "Open the record again, then save."))
            }
            if let error = invalidDocumentDraft(mutation, fields: fields) { return .failure(error) }
            let data = recordData(moduleId: moduleId, mutation: mutation, action: action, fields: fields, existing: existing, includeDefaults: false)
            if let message = missingRequiredFields(data, fields: fields, creating: false) {
                return .failure(ProductUIWriteError(message: message))
            }
            return .success(ProductUIWriteRequest(method: "PATCH", path: "\(base)/\(recordId)", body: .object([
                "mutationId": .string(mutationId),
                "expectedRevision": .number(Double(revision)),
                "data": .object(data),
            ])))
        case "record.toggle":
            guard let recordId = mutation.recordId, let revision = mutation.expectedRevision, revision >= 1,
                  let field = action["recordField"]?.string,
                  field.range(of: "^[A-Za-z][A-Za-z0-9_]{0,79}$", options: .regularExpression) != nil,
                  let current = existing?.data[field]?.bool else {
                return .failure(ProductUIWriteError(message: "Open the record again, then try."))
            }
            return .success(ProductUIWriteRequest(method: "PATCH", path: "\(base)/\(recordId)", body: .object([
                "mutationId": .string(mutationId),
                "expectedRevision": .number(Double(revision)),
                "data": .object([field: .bool(!current)]),
            ])))
        case "record.delete", "record.restore", "record.purge":
            guard let recordId = mutation.recordId, let revision = mutation.expectedRevision, revision >= 1 else {
                return .failure(ProductUIWriteError(message: "Open the record again, then try."))
            }
            let path = mutation.family == "record.restore" ? "\(base)/\(recordId)/restore"
                : mutation.family == "record.purge" ? "\(base)/\(recordId)/permanent" : "\(base)/\(recordId)"
            let method = mutation.family == "record.restore" ? "POST" : "DELETE"
            var body: [String: JSONValue] = [
                "mutationId": .string(mutationId),
                "expectedRevision": .number(Double(revision)),
            ]
            if mutation.family == "record.purge" { body["confirm"] = .bool(true) }
            if mutation.family == "record.restore" {
                let sourceRevision = mutation.payload["sourceRevision"].flatMap(Int.init) ?? revision
                guard sourceRevision >= 1 else {
                    return .failure(ProductUIWriteError(message: "Choose a valid revision to restore."))
                }
                body["sourceRevision"] = .number(Double(sourceRevision))
            }
            return .success(ProductUIWriteRequest(method: method, path: path, body: .object(body)))
        default:
            return .failure(ProductUIWriteError(message: "This action is not available on this host yet."))
        }
    }

    static func visibleRecords(_ items: [ProductUIRecord], binding: JSONValue, routeParams: [String: String] = [:]) -> [ProductUIRecord] {
        let query = binding["query"]
        if let param = query?["filterParam"]?.string, ["references", "relatedTo"].contains(param) {
            return []
        }
        // A governed query extension's filters were the server's to apply,
        // typed and from the collection definition — chapters scoped to a
        // story, episodes in numeric order. Re-filtering them here over
        // text would only disagree. A legacy binding keeps its client-side
        // filters exactly.
        let serverFiltered: Bool = {
            if case .valid = ProductUIGovernedMedia.queryExtension(of: binding) { return true }
            return false
        }()
        let filters: [String: JSONValue]
        if serverFiltered { filters = [:] }
        else if case .object(let object) = query?["filters"] { filters = object } else { filters = [:] }
        return items.filter { record in
            guard filters.allSatisfy({ key, expected in matches(record, field: key, expected: expected) }) else { return false }
            if let field = query?["membership"]?["field"]?.string,
               let param = query?["membership"]?["param"]?.string,
               let id = routeParams[param],
               record.data[field]?.array?.contains(where: { $0.string == id || $0["record"]?["recordId"]?.string == id }) != true {
                return false
            }
            guard let param = query?["filterParam"]?.string else { return true }
            if param == "folderId", let id = routeParams["folderId"] {
                return record.data["folderId"]?.string == id
                    || record.data["folderId"]?["record"]?["recordId"]?.string == id
            }
            return true
        }
    }

    private static func invalidDocumentDraft(_ mutation: ProductUIMutation, fields: [JSONValue]) -> ProductUIWriteError? {
        for field in fields where field["type"]?.string == "richText" {
            guard let id = field["id"]?.string, let raw = mutation.payload[id] else { continue }
            if (try? StructuredDocument.parse(raw)) == nil {
                return ProductUIWriteError(message: "This document could not be read. Your draft is unchanged.")
            }
        }
        return nil
    }

    /// Turns settings drafts into a typed PATCH body. Types come from the schema
    /// defaults (bool stays bool, number stays number, everything else is a string).
    /// Empty drafts are left out, so the server keeps the stored value for them;
    /// unknown keys are never sent, so the server's unknown-key validation cannot trip.
    static func settingsPatch(drafts: [String: String], fieldIds: [String], defaults: [String: JSONValue]) -> [String: JSONValue] {
        var values: [String: JSONValue] = [:]
        for id in fieldIds {
            guard let draft = drafts[id] else { continue }
            switch defaults[id] {
            case .bool:
                values[id] = .bool(["true", "yes", "1"].contains(draft.lowercased()))
            case .number:
                if let number = Double(draft) { values[id] = .number(number) }
            default:
                if !draft.isEmpty { values[id] = .string(draft) }
            }
        }
        return values
    }

    static func fieldNodes(in view: JSONValue?) -> [JSONValue] {
        guard let view else { return [] }
        var fields: [JSONValue] = []
        func walk(_ node: JSONValue) {
            if let field = node["field"] { fields.append(field) }
            node["children"]?.array?.forEach(walk)
        }
        if let root = view["root"] { walk(root) } else { walk(view) }
        return fields
    }

    private static func matches(_ record: ProductUIRecord, field: String, expected: JSONValue) -> Bool {
        switch expected {
        case .bool(let value):
            if case .bool(let stored) = record.data[field] { return stored == value }
            if record.data[field] == nil { return value == false }
            return false
        case .string(let value):
            return record.value(field) == value
        default:
            return true
        }
    }

    private static func missingRequiredFields(_ data: [String: JSONValue], fields: [JSONValue], creating: Bool) -> String? {
        for field in fields {
            guard field["required"]?.bool == true, let id = field["id"]?.string else { continue }
            if !creating && data[id] == nil { continue }
            if isFilled(data[id]) { continue }
            let label = (field["label"]?.string ?? id).lowercased()
            return "Add a \(label) before saving."
        }
        return nil
    }

    private static func isFilled(_ value: JSONValue?) -> Bool {
        switch value {
        case nil: return false
        case .string(let text): return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .array(let items): return !items.isEmpty
        default: return true
        }
    }

    private static func recordData(moduleId: String, mutation: ProductUIMutation, action: JSONValue, fields: [JSONValue], existing: ProductUIRecord?, includeDefaults: Bool) -> [String: JSONValue] {
        var data: [String: JSONValue] = [:]
        if includeDefaults, case .object(let defaults) = action["input"]?["defaults"] {
            data = defaults
        }
        let fieldsById = Dictionary(uniqueKeysWithValues: fields.compactMap { field -> (String, JSONValue)? in
            guard let id = field["id"]?.string else { return nil }
            return (id, field)
        })
        for (id, draft) in mutation.payload {
            guard let field = fieldsById[id] else { continue }
            // Older records may contain a string reference. Keep it untouched while
            // editing another field; converting it to a new structured reference
            // would require a target that may no longer exist.
            if field["type"]?.string == "recordReference",
               existing?.data[id]?.string == draft { continue }
            if let value = coerced(field, draft: draft, moduleId: moduleId) {
                data[id] = value
            } else if field["type"]?.string == "recordReference", existing?.data[id] != nil {
                data[id] = .null
            } else {
                data.removeValue(forKey: id)
            }
        }
        if let transforms = action["input"]?["transforms"]?.array {
            for transform in transforms {
                let source = transform["source"]?.string ?? "document"
                let target = transform["target"]?.string ?? "plainTextProjection"
                switch transform["transform"]?.string {
                case "richText.plainText@1":
                    let text = data[source].map { StructuredDocument.excerpt(from: $0, limit: 250_000) }
                        ?? existing?.value(target)
                        ?? ""
                    data[target] = .string(text)
                case "text.slug@1":
                    if let text = data[source]?.string ?? mutation.payload[source] {
                        data[target] = .string(text.trimmingCharacters(in: .whitespacesAndNewlines)
                            .lowercased().replacingOccurrences(of: "\\s+", with: "-", options: .regularExpression))
                    }
                default: break
                }
            }
        }
        if let title = data["title"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
            data["title"] = .string(title)
        }
        return data
    }

    private static func coerced(_ field: JSONValue, draft: String, moduleId: String) -> JSONValue? {
        let kind = field["type"]?.string ?? "text"
        let trimmed = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        switch kind {
        case "boolean":
            return .bool(["true", "yes", "1"].contains(draft.lowercased()))
        case "tags":
            let parts = trimmed.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            return .array(parts.map { .string(String($0)) })
        case "richText", "json":
            if kind == "richText", let document = try? StructuredDocument.parse(trimmed),
               let data = document.serialize().data(using: .utf8),
               let value = try? JSONDecoder().decode(JSONValue.self, from: data) {
                return value
            }
            if kind == "json", let data = trimmed.data(using: .utf8),
               let value = try? JSONDecoder().decode(JSONValue.self, from: data),
               case .object = value {
                return value
            }
            let blocks: [JSONValue] = trimmed.isEmpty ? [] : [.object([
                "id": .string("block-1"),
                "type": .string("paragraph"),
                "text": .string(trimmed),
                "marks": .array([]),
            ])]
            return .object(["schemaVersion": .string("1.0.0"), "blocks": .array(blocks)])
        case "number":
            guard let number = Double(trimmed) else { return nil }
            return .number(number)
        case "recordReference":
            guard !trimmed.isEmpty, let recordType = field["recordType"]?.string else { return nil }
            return .object(["record": .object([
                "moduleId": .string(moduleId),
                "recordType": .string(recordType),
                "recordId": .string(trimmed),
            ])])
        default:
            return trimmed.isEmpty ? nil : .string(trimmed)
        }
    }
}
