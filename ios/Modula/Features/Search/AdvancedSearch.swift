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

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var cardFill: Color {
        colorScheme == .dark
            ? Color.white.opacity(0.065)
            : Color(.secondarySystemGroupedBackground)
    }

    private var cardStroke: Color {
        Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.07)
    }

    private var controlTrackFill: Color {
        Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.06)
    }

    private var selectedSegmentFill: Color {
        // Light: systemBackground is white, and on the near-white card the
        // selected "Any" capsule disappeared. A grey a step darker than the
        // track reads as selected in both places.
        colorScheme == .dark ? Color.white.opacity(0.18) : Color.primary.opacity(0.14)
    }

    var body: some View {
        VStack(spacing: 0) {
            sheetHeader
            Divider().opacity(0.5)
            ScrollView {
                VStack(alignment: .leading, spacing: ModulaSpacing.md) {
                    wordsCard
                    identitiesCard
                    postsCard
                    engagementCard
                    datesAndOrderCard
                    if app.auth.account != nil, !query.trimmingCharacters(in: .whitespaces).isEmpty {
                        saveSearchCard
                    }
                    if let error {
                        HStack(spacing: ModulaSpacing.xs) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundStyle(.red)
                            Text(error)
                                .font(.footnote)
                                .foregroundStyle(.red)
                            Spacer(minLength: 0)
                        }
                        .padding(ModulaSpacing.sm)
                        .background(Color.red.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                }
                .padding(.horizontal, ModulaLayout.contentInset)
                .padding(.top, ModulaSpacing.md)
                .padding(.bottom, ModulaSpacing.lg)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            actionBar
        }
        .accessibilityIdentifier("search.advanced")
    }

    // MARK: - Header & Bottom Action Bar

    private var sheetHeader: some View {
        HStack(spacing: ModulaSpacing.sm) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: ModulaSpacing.xs) {
                    Text("Filters")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.primary)
                    if !draft.isEmpty {
                        Text("\(draft.activeCount)")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color.accentColor, in: Capsule())
                    }
                }
                Text(draft.isEmpty ? "Narrow search results" : "\(draft.activeCount) \(draft.activeCount == 1 ? "filter" : "filters") selected")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 32, height: 32)
                    .background(controlTrackFill, in: Circle())
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close filters")
        }
        .padding(.horizontal, ModulaLayout.contentInset)
        .padding(.top, ModulaSpacing.sm)
        .padding(.bottom, ModulaSpacing.xs)
    }

    private var actionBar: some View {
        VStack(spacing: 0) {
            Divider().opacity(0.6)
            HStack(spacing: ModulaSpacing.sm) {
                if !draft.isEmpty {
                    Button {
                        withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
                            draft = AdvancedSearchFilters()
                        }
                        HapticEngine.shared.play(.selection)
                    } label: {
                        Text("Reset")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .frame(height: 48)
                            .padding(.horizontal, ModulaSpacing.md)
                            .background(controlTrackFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("search.advanced.reset")
                }
                Button {
                    onApply(draft)
                    HapticEngine.shared.play(.selection)
                    dismiss()
                } label: {
                    let label: String = {
                        if editing != nil { return "Done" }
                        if draft.isEmpty { return "Show results" }
                        return "Apply · \(draft.activeCount)"
                    }()
                    Text(label)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 48)
                        .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("search.advanced.apply")
            }
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.top, ModulaSpacing.sm)
            .padding(.bottom, ModulaSpacing.sm)
            .background(.ultraThinMaterial)
        }
    }

    // MARK: - Section Cards

    private var wordsCard: some View {
        sectionCard("Words") {
            inputRow(symbol: "text.quote", label: "Exact phrase",
                     placeholder: "Match exact words", text: $draft.exactPhrase)
            cardDivider
            inputRow(symbol: "minus.circle", label: "Exclude words",
                     placeholder: "Comma separated", text: $draft.excludeWords,
                     autocapitalize: false)
        }
    }

    private var identitiesCard: some View {
        sectionCard("Identities") {
            inputRow(symbol: "at", label: "From @handles",
                     placeholder: "Comma separated", text: $draft.authorHandles,
                     autocapitalize: false, autocorrect: false)
            cardDivider
            inputRow(symbol: "person.2", label: "Mentioning @handles",
                     placeholder: "Comma separated", text: $draft.mentionedHandles,
                     autocapitalize: false, autocorrect: false)
        }
    }

    private var postsCard: some View {
        sectionCard("Posts", footer: "Media, link, type, and engagement filters match posts only.") {
            triStateRow("Media", symbol: "photo.on.rectangle.angled", value: $draft.hasMedia)
            cardDivider
            triStateRow("Link", symbol: "link", value: $draft.hasLink)
            cardDivider
            VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                Text("Post type")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                let postTypes: [(id: String, title: String, symbol: String)] = [
                    ("text", "Text", "text.alignleft"),
                    ("module", "Module", "cube"),
                    ("long", "Long post", "doc.text"),
                    ("article", "Article", "newspaper"),
                ]
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    ForEach(postTypes, id: \.id) { option in
                        let selected = draft.postKinds.contains(option.id)
                        Button {
                            withAnimation(reduceMotion ? nil : .snappy(duration: 0.18)) {
                                if selected { draft.postKinds.remove(option.id) }
                                else { draft.postKinds.insert(option.id) }
                            }
                            HapticEngine.shared.play(.selection)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: selected ? "checkmark.circle.fill" : option.symbol)
                                    .font(.system(size: 14, weight: .semibold))
                                Text(option.title)
                                    .font(.subheadline.weight(selected ? .semibold : .medium))
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .foregroundStyle(selected ? .white : .primary)
                            .padding(.horizontal, 12)
                            .frame(height: 40)
                            .background(
                                selected ? Color.accentColor : controlTrackFill,
                                in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                            )
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
            }
            .padding(.horizontal, ModulaSpacing.md)
            .padding(.vertical, 12)
        }
    }

    private var engagementCard: some View {
        sectionCard("Minimum engagement") {
            minimumRow("Likes", symbol: "heart", value: $draft.minLikes)
            cardDivider
            minimumRow("Replies", symbol: "bubble.left", value: $draft.minReplies)
            cardDivider
            minimumRow("Reposts", symbol: "arrow.2.squarepath", value: $draft.minReposts)
        }
    }

    private var datesAndOrderCard: some View {
        sectionCard("Date range & order") {
            VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text("Order")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                }
                segmentedControl(
                    options: [
                        (label: "Relevant", value: String?.none),
                        (label: "Newest", value: String?.some("recent")),
                        (label: "Oldest", value: String?.some("oldest")),
                    ],
                    selection: $draft.sort
                )
            }
            .padding(.horizontal, ModulaSpacing.md)
            .padding(.vertical, 12)

            cardDivider

            VStack(spacing: 0) {
                Toggle(isOn: Binding(
                    get: { draft.createdAfter != nil },
                    set: { on in
                        withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
                            draft.createdAfter = on ? (draft.createdAfter ?? Date()) : nil
                        }
                    }
                )) {
                    Label("From date", systemImage: "calendar")
                        .font(.subheadline.weight(.medium))
                }
                .padding(.horizontal, ModulaSpacing.md)
                .frame(minHeight: 48)

                if draft.createdAfter != nil {
                    DatePicker("From", selection: Binding(
                        get: { draft.createdAfter ?? Date() },
                        set: { draft.createdAfter = $0 }
                    ), displayedComponents: .date)
                    .datePickerStyle(.compact)
                    .padding(.horizontal, ModulaSpacing.md)
                    .padding(.bottom, 12)
                }
            }

            cardDivider

            VStack(spacing: 0) {
                Toggle(isOn: Binding(
                    get: { draft.createdBefore != nil },
                    set: { on in
                        withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
                            draft.createdBefore = on ? (draft.createdBefore ?? Date()) : nil
                        }
                    }
                )) {
                    Label("To date", systemImage: "calendar.badge.clock")
                        .font(.subheadline.weight(.medium))
                }
                .padding(.horizontal, ModulaSpacing.md)
                .frame(minHeight: 48)

                if draft.createdBefore != nil {
                    DatePicker("To", selection: Binding(
                        get: { draft.createdBefore ?? Date() },
                        set: { draft.createdBefore = Calendar.current.date(byAdding: DateComponents(day: 1, second: -1), to: Calendar.current.startOfDay(for: $0)) }
                    ), displayedComponents: .date)
                    .datePickerStyle(.compact)
                    .padding(.horizontal, ModulaSpacing.md)
                    .padding(.bottom, 12)
                }
            }
        }
    }

    private var saveSearchCard: some View {
        sectionCard("Keep this search",
                    footer: "Private to your account. Nothing runs it while you are away; opening it searches again, so blocks and private posts are always current.") {
            inputRow(symbol: "bookmark", label: "Name",
                     placeholder: "Name for this search", text: $name)
            cardDivider
            Button {
                Task { await save() }
            } label: {
                HStack(spacing: 6) {
                    if busy {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "bookmark.fill")
                            .font(.system(size: 13, weight: .semibold))
                    }
                    Text(editing == nil ? "Save to my account" : "Save changes")
                        .font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(Color.accentColor)
                .frame(maxWidth: .infinity)
                .frame(height: 44)
            }
            .buttonStyle(.plain)
            .disabled(busy || name.trimmingCharacters(in: .whitespaces).isEmpty)
            .opacity(busy || name.trimmingCharacters(in: .whitespaces).isEmpty ? 0.45 : 1)
            .padding(.horizontal, ModulaSpacing.md)
            .padding(.vertical, 4)
        }
    }

    // MARK: - Reusable Filter Controls

    private func sectionCard<Content: View>(
        _ title: String,
        footer: String? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .textCase(.uppercase)
                .padding(.horizontal, 4)
            VStack(spacing: 0) {
                content()
            }
            .background(cardFill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(cardStroke, lineWidth: 1)
            )
            if let footer {
                Text(footer)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
            }
        }
    }

    private var cardDivider: some View {
        Divider()
            .opacity(0.45)
            .padding(.leading, ModulaSpacing.md)
    }

    private func inputRow(
        symbol: String,
        label: String,
        placeholder: String,
        text: Binding<String>,
        autocapitalize: Bool = true,
        autocorrect: Bool = true
    ) -> some View {
        HStack(spacing: ModulaSpacing.sm) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                TextField(label, text: text, prompt: Self.prompt(placeholder))
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .textInputAutocapitalization(autocapitalize ? .sentences : .never)
                    .autocorrectionDisabled(!autocorrect)
            }
            if !text.wrappedValue.isEmpty {
                Button {
                    text.wrappedValue = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(.tertiary)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear \(label)")
            }
        }
        .padding(.horizontal, ModulaSpacing.md)
        .padding(.vertical, 10)
    }

    private func triStateRow(_ title: String, symbol: String, value: Binding<Bool?>) -> some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
            }
            segmentedControl(
                options: [
                    (label: "Any", value: Bool?.none),
                    (label: "With", value: Bool?.some(true)),
                    (label: "Without", value: Bool?.some(false)),
                ],
                selection: value
            )
        }
        .padding(.horizontal, ModulaSpacing.md)
        .padding(.vertical, 12)
    }

    private func segmentedControl<T: Equatable>(
        options: [(label: String, value: T)],
        selection: Binding<T>
    ) -> some View {
        HStack(spacing: 4) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                let isSelected = selection.wrappedValue == option.value
                Button {
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.18)) {
                        selection.wrappedValue = option.value
                    }
                    HapticEngine.shared.play(.selection)
                } label: {
                    Text(option.label)
                        .font(.footnote.weight(isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? .primary : .secondary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 34)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(isSelected ? selectedSegmentFill : .clear)
                                .shadow(color: isSelected && colorScheme == .light ? .black.opacity(0.08) : .clear,
                                        radius: 2, y: 1)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(controlTrackFill, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    private func minimumRow(_ title: String, symbol: String, value: Binding<Int?>) -> some View {
        let presets: [Int?] = [nil, 5, 25, 100]
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 20)
                Text(title)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                Spacer(minLength: 0)
                TextField("Any", text: Binding(
                    get: { value.wrappedValue.map(String.init) ?? "" },
                    set: { value.wrappedValue = Int($0.filter(\.isNumber)).flatMap { $0 > 0 ? $0 : nil } }
                ), prompt: Self.prompt("Any"))
                .font(.subheadline.monospacedDigit())
                .keyboardType(.numberPad)
                .multilineTextAlignment(.trailing)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .frame(width: 78)
                .background(controlTrackFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            HStack(spacing: 6) {
                ForEach(Array(presets.enumerated()), id: \.offset) { _, preset in
                    let isSelected = value.wrappedValue == preset
                    let isActiveThreshold = isSelected && preset != nil
                    let label = preset.map { "\($0)+" } ?? "Any"
                    Button {
                        withAnimation(reduceMotion ? nil : .snappy(duration: 0.16)) {
                            value.wrappedValue = preset
                        }
                        HapticEngine.shared.play(.selection)
                    } label: {
                        Text(label)
                            .font(.caption.weight(isSelected ? .semibold : .medium))
                            .foregroundStyle(isActiveThreshold ? .white : (isSelected ? .primary : .secondary))
                            .frame(maxWidth: .infinity)
                            .frame(height: 30)
                            .background(
                                isActiveThreshold ? Color.accentColor : (isSelected ? selectedSegmentFill : controlTrackFill),
                                in: Capsule()
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }
        }
        .padding(.horizontal, ModulaSpacing.md)
        .padding(.vertical, 10)
    }

    /// Placeholder ink at a contrast that stays legible in Light and Dark
    /// Mode (the system placeholder grey drops too low on the sheet).
    static func prompt(_ text: String) -> Text {
        Text(text).foregroundStyle(Color.primary.opacity(0.55))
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
                ModulaSheet(sizing: .full, contentScrolls: true) {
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
