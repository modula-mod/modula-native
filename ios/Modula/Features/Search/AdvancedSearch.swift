import Foundation
import SwiftUI

/// Find 406: advanced social search filters and the account's private
/// saved searches.
///
/// What already existed: a bookmark on the search field keeping the
/// words alone, on this iPhone, and server saved-search routes nothing
/// in the app called. The local bookmark stays exactly what it was --
/// words a person kept on their phone are never uploaded behind their
/// back. This is the other, explicit thing: filters the server checks
/// against the live rows at read time (a block, a private audience or a
/// deletion wins over the index, counts included), and a named search
/// a person chooses to keep on their account, private to that account,
/// editable and removable. There is no digest or alert here: nothing
/// runs a saved search while you are away, and the screen does not
/// pretend otherwise.
struct AdvancedSearchFilters: Equatable, Sendable {
    var exactPhrase = ""
    var excludeWords = ""
    var authorHandles = ""
    var mentionedHandles = ""
    var hasMedia: Bool?
    var hasLink: Bool?
    var minLikes: Int?
    var minReplies: Int?
    var minReposts: Int?
    var postKinds: Set<String> = []
    var createdAfter: Date?
    var createdBefore: Date?
    /// nil is the server default (relevance); "recent" / "oldest" otherwise.
    var sort: String?

    static let postKindOptions: [(id: String, title: String)] = [
        ("text", "Text"), ("media", "Media"), ("link", "Link"),
        ("module", "Module"), ("long", "Long post"), ("article", "Article"),
    ]

    var isEmpty: Bool { self == AdvancedSearchFilters() }

    var activeCount: Int {
        var count = 0
        if !exactPhrase.trimmingCharacters(in: .whitespaces).isEmpty { count += 1 }
        if !excludeWords.trimmingCharacters(in: .whitespaces).isEmpty { count += 1 }
        if !authorHandles.trimmingCharacters(in: .whitespaces).isEmpty { count += 1 }
        if !mentionedHandles.trimmingCharacters(in: .whitespaces).isEmpty { count += 1 }
        if hasMedia != nil { count += 1 }
        if hasLink != nil { count += 1 }
        if minLikes != nil { count += 1 }
        if minReplies != nil { count += 1 }
        if minReposts != nil { count += 1 }
        if !postKinds.isEmpty { count += 1 }
        if createdAfter != nil || createdBefore != nil { count += 1 }
        if sort != nil { count += 1 }
        return count
    }

    /// Query parameters, only for what is really set. The server parses
    /// strictly, so a handle it cannot read is an error the person sees,
    /// never a silent unfiltered search.
    var queryParameters: [(String, String)] {
        var out: [(String, String)] = []
        func text(_ key: String, _ value: String) {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { out.append((key, trimmed)) }
        }
        text("exactPhrase", exactPhrase)
        text("excludeWords", excludeWords)
        text("authorHandles", authorHandles)
        text("mentionedHandles", mentionedHandles)
        if let hasMedia { out.append(("hasMedia", hasMedia ? "true" : "false")) }
        if let hasLink { out.append(("hasLink", hasLink ? "true" : "false")) }
        if let minLikes { out.append(("minLikes", String(minLikes))) }
        if let minReplies { out.append(("minReplies", String(minReplies))) }
        if let minReposts { out.append(("minReposts", String(minReposts))) }
        if !postKinds.isEmpty { out.append(("postKinds", postKinds.sorted().joined(separator: ","))) }
        if let createdAfter { out.append(("createdAfter", Self.iso.string(from: createdAfter))) }
        if let createdBefore { out.append(("createdBefore", Self.iso.string(from: createdBefore))) }
        if let sort { out.append(("sort", sort)) }
        return out
    }

    /// The same filters as a request body, for saving. Arrays stay
    /// arrays where the server stores them that way.
    var bodyFields: [String: JSONValue] {
        var out: [String: JSONValue] = [:]
        for (key, value) in queryParameters {
            switch key {
            case "excludeWords", "authorHandles", "mentionedHandles", "postKinds":
                out[key] = .array(value.split(separator: ",").map { .string($0.trimmingCharacters(in: .whitespaces)) })
            case "hasMedia", "hasLink":
                out[key] = .bool(value == "true")
            case "minLikes", "minReplies", "minReposts":
                if let number = Int(value) { out[key] = .number(Double(number)) }
            default:
                out[key] = .string(value)
            }
        }
        return out
    }

    /// Read back what the server stored. Unknown keys are ignored, not
    /// guessed at; a sort of "relevance" is the default, so it comes
    /// back as no sort rather than a filter that does nothing.
    init(stored value: JSONValue?) {
        guard let value else { return }
        exactPhrase = value["exactPhrase"]?.string ?? ""
        excludeWords = Self.joined(value["excludeWords"])
        authorHandles = Self.joined(value["authorHandles"])
        mentionedHandles = Self.joined(value["mentionedHandles"])
        hasMedia = value["hasMedia"]?.bool
        hasLink = value["hasLink"]?.bool
        minLikes = value["minLikes"]?.int
        minReplies = value["minReplies"]?.int
        minReposts = value["minReposts"]?.int
        postKinds = Set((value["postKinds"]?.array ?? []).compactMap(\.string))
        createdAfter = value["createdAfter"]?.string.flatMap { Self.iso.date(from: $0) }
        createdBefore = value["createdBefore"]?.string.flatMap { Self.iso.date(from: $0) }
        let storedSort = value["sort"]?.string
        sort = (storedSort == "recent" || storedSort == "oldest") ? storedSort : nil
    }

    init() {}

    private static func joined(_ value: JSONValue?) -> String {
        (value?.array ?? []).compactMap(\.string).joined(separator: ", ")
    }

    /// Stored, not computed: as a computed var this built a fresh
    /// formatter on every access. Read-only after configuration.
    nonisolated(unsafe) static let iso: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()
}

/// One named search on the account. Private by construction: the routes
/// answer only the signed-in account's own rows.
struct SavedSocialSearch: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let query: String
    let filters: AdvancedSearchFilters
    let entityTypes: [String]

    init?(value: JSONValue) {
        guard let id = value["savedSearchId"]?.string,
              let name = value["name"]?.string,
              let query = value["query"]?.string else { return nil }
        self.id = id
        self.name = name
        self.query = query
        self.filters = AdvancedSearchFilters(stored: value["filters"])
        self.entityTypes = (value["filters"]?["entityTypes"]?.array ?? []).compactMap(\.string)
    }
}

struct SavedSearchService: Sendable {
    let client: GreenfieldClient

    func list() async throws -> [SavedSocialSearch] {
        let value = try await client.authenticatedJSON("GET", path: "/v1/search/saved")
        return (value["items"]?.array ?? []).compactMap(SavedSocialSearch.init(value:))
    }

    func create(name: String, query: String, filters: AdvancedSearchFilters, entityTypes: [String]) async throws {
        var body = filters.bodyFields
        body["name"] = .string(name)
        body["query"] = .string(query)
        if !entityTypes.isEmpty { body["entityTypes"] = .array(entityTypes.map { JSONValue.string($0) }) }
        _ = try await client.authenticatedJSON("POST", path: "/v1/search/saved", body: .object(body))
    }

    func update(id: String, name: String, query: String, filters: AdvancedSearchFilters, entityTypes: [String]) async throws {
        var body = filters.bodyFields
        body["name"] = .string(name)
        body["query"] = .string(query)
        if !entityTypes.isEmpty { body["entityTypes"] = .array(entityTypes.map { JSONValue.string($0) }) }
        _ = try await client.authenticatedJSON("PATCH", path: "/v1/search/saved/\(Self.escaped(id))", body: .object(body))
    }

    func delete(id: String) async throws {
        _ = try await client.authenticatedJSON("DELETE", path: "/v1/search/saved/\(Self.escaped(id))")
    }

    private static func escaped(_ value: String) -> String {
        value.addingPercentEncoding(withAllowedCharacters: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? value
    }
}

/// The filters editor. Applying hands the filters back to Search, which
/// runs them in the full-body panel it already lives in; saving is a
/// separate, named, explicit act.
struct AdvancedSearchEditor: View {
    let query: String
    let entityTypes: [String]
    /// Set when editing a saved search in place, rather than the search
    /// on screen.
    var editing: SavedSocialSearch? = nil
    let onApply: (AdvancedSearchFilters) -> Void
    var onSaved: () -> Void = {}

    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var draft: AdvancedSearchFilters
    @State private var name = ""
    @State private var busy = false
    @State private var error: String?

    init(query: String, entityTypes: [String], filters: AdvancedSearchFilters,
         editing: SavedSocialSearch? = nil,
         onApply: @escaping (AdvancedSearchFilters) -> Void,
         onSaved: @escaping () -> Void = {}) {
        self.query = query
        self.entityTypes = entityTypes
        self.editing = editing
        self.onApply = onApply
        self.onSaved = onSaved
        _draft = State(initialValue: filters)
        _name = State(initialValue: editing?.name ?? "")
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Words") {
                    TextField("Exact phrase", text: $draft.exactPhrase, prompt: Self.prompt("Exact phrase"))
                        .modulaTextFieldStyle(.plain)
                    TextField("Exclude words, comma separated", text: $draft.excludeWords,
                              prompt: Self.prompt("Exclude words, comma separated"))
                        .modulaTextFieldStyle(.plain)
                        .textInputAutocapitalization(.never)
                }
                Section("Identities") {
                    TextField("From @handles, comma separated", text: $draft.authorHandles,
                              prompt: Self.prompt("From @handles, comma separated"))
                        .modulaTextFieldStyle(.plain)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField("Mentioning @handles", text: $draft.mentionedHandles,
                              prompt: Self.prompt("Mentioning @handles"))
                        .modulaTextFieldStyle(.plain)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                }
                Section {
                    triState("Media", $draft.hasMedia)
                    triState("Link", $draft.hasLink)
                    // Media and Link are the Media / Link pickers just
                    // above (Either / With / Without); listing them again
                    // as kind toggles showed each filter twice.
                    ForEach(AdvancedSearchFilters.postKindOptions.filter { !["media", "link"].contains($0.id) }, id: \.id) { option in
                        Toggle(option.title, isOn: Binding(
                            get: { draft.postKinds.contains(option.id) },
                            set: { on in
                                if on { draft.postKinds.insert(option.id) } else { draft.postKinds.remove(option.id) }
                            }
                        ))
                    }
                } header: {
                    Text("Posts")
                } footer: {
                    Text("Media, link, kind and count filters can only match posts.")
                }
                Section("At least") {
                    minimum("Likes", $draft.minLikes)
                    minimum("Replies", $draft.minReplies)
                    minimum("Reposts", $draft.minReposts)
                }
                Section("Dates and order") {
                    Toggle("From a date", isOn: Binding(
                        get: { draft.createdAfter != nil },
                        set: { draft.createdAfter = $0 ? (draft.createdAfter ?? Date()) : nil }
                    ))
                    if draft.createdAfter != nil {
                        DatePicker("From", selection: Binding(
                            get: { draft.createdAfter ?? Date() },
                            set: { draft.createdAfter = $0 }
                        ), displayedComponents: .date)
                    }
                    Toggle("To a date", isOn: Binding(
                        get: { draft.createdBefore != nil },
                        set: { draft.createdBefore = $0 ? (draft.createdBefore ?? Date()) : nil }
                    ))
                    if draft.createdBefore != nil {
                        DatePicker("To", selection: Binding(
                            get: { draft.createdBefore ?? Date() },
                            set: { draft.createdBefore = Calendar.current.date(byAdding: DateComponents(day: 1, second: -1), to: Calendar.current.startOfDay(for: $0)) }
                        ), displayedComponents: .date)
                    }
                    Picker("Order", selection: $draft.sort) {
                        Text("Most relevant").tag(String?.none)
                        Text("Newest first").tag(String?.some("recent"))
                        Text("Oldest first").tag(String?.some("oldest"))
                    }
                }
                if app.auth.account != nil, !query.trimmingCharacters(in: .whitespaces).isEmpty {
                    Section {
                        TextField("Name for this search", text: $name)
                            .modulaTextFieldStyle(.plain)
                        Button(editing == nil ? "Save to my account" : "Save changes") {
                            Task { await save() }
                        }
                        .disabled(busy || name.trimmingCharacters(in: .whitespaces).isEmpty)
                    } header: {
                        Text("Keep this search")
                    } footer: {
                        Text("Private to your account. Nothing runs it while you are away; opening it searches again, so blocks and private posts are always current.")
                    }
                }
                if let error {
                    Section { Text(error).foregroundStyle(.red) }
                }
                if !draft.isEmpty {
                    Section {
                        Button("Clear all filters", role: .destructive) { draft = AdvancedSearchFilters() }
                    }
                }
            }
            .navigationTitle("Search filters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(editing == nil ? "Search" : "Done") {
                        onApply(draft)
                        dismiss()
                    }
                    .accessibilityIdentifier("search.advanced.apply")
                }
            }
        }
        .accessibilityIdentifier("search.advanced")
    }

    /// Placeholder ink at a contrast that stays legible in Light and Dark
    /// Mode (the system placeholder grey drops too low on the sheet).
    static func prompt(_ text: String) -> Text {
        Text(text).foregroundStyle(Color.primary.opacity(0.62))
    }

    private func triState(_ title: String, _ value: Binding<Bool?>) -> some View {
        Picker(title, selection: value) {
            Text("Either").tag(Bool?.none)
            Text("With").tag(Bool?.some(true))
            Text("Without").tag(Bool?.some(false))
        }
    }

    private func minimum(_ title: String, _ value: Binding<Int?>) -> some View {
        HStack {
            Text(title)
            Spacer()
            TextField("Any", text: Binding(
                get: { value.wrappedValue.map(String.init) ?? "" },
                set: { value.wrappedValue = Int($0.filter(\.isNumber)).flatMap { $0 > 0 ? $0 : nil } }
            ), prompt: Self.prompt("Any"))
            .keyboardType(.numberPad)
            .multilineTextAlignment(.trailing)
            .frame(width: 90)
        }
    }

    private func save() async {
        busy = true
        defer { busy = false }
        do {
            let service = SavedSearchService(client: app.client)
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            if let editing {
                try await service.update(id: editing.id, name: trimmed, query: query, filters: draft, entityTypes: entityTypes)
            } else {
                try await service.create(name: trimmed, query: query, filters: draft, entityTypes: entityTypes)
            }
            onSaved()
            onApply(draft)
            dismiss()
        } catch let api as APIError {
            error = api.userFacingMessage
        } catch {
            self.error = "Could not save this search."
        }
    }
}

/// The account's saved searches, in Search itself. Signed out it is not
/// there at all; a server too old for the routes says so once, quietly,
/// rather than showing an empty list that looks like an answer.
struct SavedSocialSearchesRow: View {
    let reloadToken: Int
    /// Reports the loaded saved queries (bookmark state in the header).
    var onLoaded: ([String]) -> Void = { _ in }
    let onOpen: (SavedSocialSearch) -> Void

    @Environment(AppEnvironment.self) private var app
    @State private var items: [SavedSocialSearch] = []
    @State private var loaded = false
    @State private var loadFailed = false
    @State private var editing: SavedSocialSearch?
    @State private var localReload = 0

    var body: some View {
        Group {
            if app.auth.account != nil, loaded, loadFailed {
                VStack(alignment: .leading, spacing: 0) {
                    PanelSectionTitle(title: "Saved on your account")
                    Text("Your saved searches could not be loaded.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Button("Try again") { localReload += 1 }
                        .font(.footnote.weight(.semibold))
                        .frame(minHeight: 44)
                }
                .accessibilityIdentifier("search.saved-account-error")
            } else if app.auth.account != nil, loaded, !items.isEmpty {
                VStack(alignment: .leading, spacing: 0) {
                    PanelSectionTitle(title: "Saved on your account")
                    ForEach(items) { item in
                        SearchSwipeActionsRow(
                            shareURL: SearchShare.url(for: item.query),
                            shareSummary: SearchShare.summary(for: item.query),
                            onDelete: {
                                Task {
                                    try? await SavedSearchService(client: app.client).delete(id: item.id)
                                    localReload += 1
                                }
                            }
                        ) {
                            PanelNavRow(symbol: "bookmark", title: item.name,
                                        identifier: "search.saved-account.\(item.id)") {
                                onOpen(item)
                            }
                        }
                        .contextMenu {
                            ShareLink(item: SearchShare.url(for: item.query),
                                      subject: Text("Search modula"),
                                      message: Text(SearchShare.summary(for: item.query))) {
                                Label("Share search", systemImage: "square.and.arrow.up")
                            }
                            Button("Edit filters", systemImage: "slider.horizontal.3") { editing = item }
                            Button("Remove", systemImage: "bookmark.slash", role: .destructive) {
                                Task {
                                    try? await SavedSearchService(client: app.client).delete(id: item.id)
                                    localReload += 1
                                }
                            }
                        }
                    }
                }
                .accessibilityIdentifier("search.saved-account")
            }
        }
        .task(id: "\(reloadToken)-\(localReload)-\(app.auth.account?.accountId ?? "")") {
            guard app.auth.account != nil else { items = []; loaded = false; loadFailed = false; return }
            do {
                items = try await SavedSearchService(client: app.client).list()
                loadFailed = false
            } catch {
                // A cancelled load is a newer load taking over, not an answer.
                if Task.isCancelled { return }
                items = []
                loadFailed = true
            }
            loaded = true
            onLoaded(items.map(\.query))
        }
        .sheet(item: $editing) { item in
            Group {
                ModulaSheet(sizing: .form) {
                    AdvancedSearchEditor(query: item.query, entityTypes: item.entityTypes,
                                         filters: item.filters, editing: item,
                                         onApply: { _ in localReload += 1 },
                                         onSaved: { localReload += 1 })
                }
            }
            .modulaSheetStyle()
        }
    }
}
