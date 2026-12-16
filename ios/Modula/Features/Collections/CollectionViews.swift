import SwiftUI

/// Screen customisation slice 1: how the Collections list is ordered on
/// this device. Only this raw value is persisted (see `collections.sort`
/// in `CollectionsView`) — no collection ids, names or search history, so
/// it carries nothing about an identity and needs no account purge.
enum CollectionsSort: String, CaseIterable, Identifiable {
    case recentlyUpdated
    case name
    case mostPosts

    var id: String { rawValue }

    var title: String {
        switch self {
        case .recentlyUpdated: "Recently updated"
        case .name: "Name"
        case .mostPosts: "Most posts"
        }
    }

    var symbol: String {
        switch self {
        case .recentlyUpdated: "clock"
        case .name: "textformat.abc"
        case .mostPosts: "rectangle.stack"
        }
    }

    /// An unknown stored value (a future build, a hand-edited default)
    /// falls back to the original order rather than guessing.
    static func resolved(_ rawValue: String) -> CollectionsSort {
        CollectionsSort(rawValue: rawValue) ?? .recentlyUpdated
    }
}

/// Pure Collections list presentation: in-memory name search plus a
/// deterministic sort. The default Saved collection always comes first,
/// whichever sort is chosen; manual reorder and cover choice stay server
/// work (`serverReorder` is false), so nothing here imitates them locally.
enum CollectionsListPresentation {
    static func visible(
        _ collections: [ModulaCollection],
        query: String,
        sort: CollectionsSort,
        onlyWithPosts: Bool = false
    ) -> [ModulaCollection] {
        var matches = nameMatches(collections, query: query)
        // Find 814: the default Saved collection is never hidden by this —
        // its own record carries no item ids, so "empty" would be a guess.
        if onlyWithPosts {
            matches = matches.filter { $0.isDefault || !$0.itemIDs.isEmpty }
        }
        return matches.sorted { areInOrder($0, $1, sort: sort) }
    }

    /// Find 814: why no collection of the person's own is on screen.
    /// A name that matches nothing and names the filter hid are different
    /// facts, and each keeps its own way back.
    enum EmptyState: Equatable {
        /// A query whose words match no collection name at all.
        case noNameMatch
        /// A query that matches only empty collections of the person's
        /// own, which "Only with posts" is hiding — whether or not the
        /// default Saved collection also matches.
        case matchesHiddenByFilter
        /// No query, and every collection of the person's own is empty.
        case allHiddenByFilter
    }

    static func emptyState(
        _ collections: [ModulaCollection],
        query: String,
        onlyWithPosts: Bool
    ) -> EmptyState? {
        let matches = nameMatches(collections, query: query)
        let userMatches = matches.filter { !$0.isDefault }
        let visibleUser = onlyWithPosts
            ? userMatches.filter { !$0.itemIDs.isEmpty }
            : userMatches
        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return onlyWithPosts && !userMatches.isEmpty && visibleUser.isEmpty
                ? .allHiddenByFilter : nil
        }
        if matches.isEmpty { return .noNameMatch }
        if !userMatches.isEmpty, visibleUser.isEmpty { return .matchesHiddenByFilter }
        return nil
    }

    private static func nameMatches(
        _ collections: [ModulaCollection],
        query: String
    ) -> [ModulaCollection] {
        let needle = folded(query.trimmingCharacters(in: .whitespacesAndNewlines))
        return needle.isEmpty
            ? collections
            : collections.filter { folded($0.name).contains(needle) }
    }

    private static func folded(_ value: String) -> String {
        value.folding(
            options: [.caseInsensitive, .diacriticInsensitive],
            locale: Locale(identifier: "en_GB")
        )
    }

    private static func areInOrder(
        _ lhs: ModulaCollection,
        _ rhs: ModulaCollection,
        sort: CollectionsSort
    ) -> Bool {
        if lhs.isDefault != rhs.isDefault { return lhs.isDefault }
        switch sort {
        case .recentlyUpdated:
            if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
        case .name:
            break
        case .mostPosts:
            if lhs.itemCount != rhs.itemCount { return lhs.itemCount > rhs.itemCount }
            if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
        }
        // One shared tie-break, so equal rows never swap places between visits.
        let names = lhs.name.localizedCaseInsensitiveCompare(rhs.name)
        if names != .orderedSame { return names == .orderedAscending }
        return lhs.id < rhs.id
    }
}

struct CollectionsView: View {
    @Environment(AppEnvironment.self) private var app
    @State private var showCreate = false
    @State private var newName = ""
    @State private var pendingDelete: ModulaCollection?
    /// In memory only: a collection name typed here is never stored.
    @State private var query = ""
    /// Device view preference: the sort raw value and nothing else.
    @AppStorage("collections.sort") private var sortRaw = CollectionsSort.recentlyUpdated.rawValue
    /// Device view preference only, like the sort: no ids or names.
    @AppStorage("collections.onlyWithPosts") private var onlyWithPosts = false
    /// Find 786: New Collection is typing-first, so it declares one target.
    @FocusState private var newNameFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var sort: CollectionsSort { CollectionsSort.resolved(sortRaw) }
    private var snappy: Animation? { reduceMotion ? nil : .snappy }
    private var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var visibleCollections: [ModulaCollection] {
        CollectionsListPresentation.visible(app.collections.collections, query: query, sort: sort,
                                            onlyWithPosts: onlyWithPosts)
    }

    var body: some View {
        let visible = visibleCollections
        let visibleDefault = visible.filter(\.isDefault)
        let visibleUser = visible.filter { !$0.isDefault }
        let emptyState = CollectionsListPresentation.emptyState(
            app.collections.collections, query: query, onlyWithPosts: onlyWithPosts)
        List {
            if let error = app.collections.error { Text(error).foregroundStyle(.red) }
            Section {
                Text(app.collections.capabilities.serverCollections
                     ? "Named collections sync with your Modula account. A private on-device cache keeps them responsive when you’re offline."
                     : "Save posts on this iPhone. Collections aren’t synced — there isn’t a collections API.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            // The default Saved collection stays first under every sort.
            if !visibleDefault.isEmpty {
                Section {
                    ForEach(visibleDefault) { collection in
                        NavigationLink(value: AppRoute.saved(.root)) {
                            CollectionCard(collection: collection, itemCountOverride: app.saved.posts.count)
                        }
                        .hoverEffect(.highlight)
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel("\(collection.name), \(app.saved.posts.count) saved items")
                    }
                }
            }
            // Find 814: the explanation stands on its own, never inside a
            // section the search or the filter can suppress. Names the
            // filter hid are never reported as names that match nothing,
            // and every case keeps a way back.
            if let emptyState {
                Section {
                    VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                        Text(emptyStateMessage(emptyState))
                            .foregroundStyle(.secondary)
                        if emptyState != .noNameMatch { showAllCollectionsButton }
                        if emptyState != .allHiddenByFilter { clearSearchButton }
                    }
                }
            }
            if !visibleUser.isEmpty || (trimmedQuery.isEmpty && app.collections.userCollections.isEmpty) {
                Section {
                    ForEach(visibleUser) { collection in
                        NavigationLink(value: AppRoute.collections(.collection(collection.id))) {
                            CollectionCard(collection: collection)
                        }
                        .hoverEffect(.highlight)
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel("\(collection.name), \(collection.itemCount) saved items")
                    }
                    .onDelete(perform: delete)
                    // First-run nudge instead of an empty section. A search
                    // that finds nothing is not a first run, so it never
                    // shows while a query is active.
                    if app.collections.userCollections.isEmpty {
                        Button {
                            showCreate = true
                            HapticEngine.shared.play(.contextOpen)
                        } label: {
                            Label("Create your first collection", systemImage: "folder.badge.plus")
                                .foregroundStyle(.primary)
                                .frame(minHeight: ModulaLayout.minimumTouch)
                        }
                        .accessibilityIdentifier("collections.createFirst")
                    }
                } footer: {
                    Text(app.collections.capabilities.serverCollections
                         ? "Collections sync with your account."
                         : "Saved on this iPhone only.")
                }
            }
        }
        .modulaSoftScrollEdge()
        // Local name filter over the loaded collections, no extra requests.
        .searchable(text: $query, prompt: "Search collections")
        // Find 739: a search list gives the keyboard up as soon as it scrolls.
        .scrollDismissesKeyboard(.immediately)
        .refreshableIf(app.collections.capabilities.serverCollections) {
            await app.collections.refresh()
        }
        .task {
            if app.collections.capabilities.serverCollections {
                await app.collections.refresh()
            }
            await app.saved.load()
        }
        .navigationTitle("Collections")
        // Inline like the rest of the app: an inherited large title stuck over the first row.
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !app.collections.userCollections.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Picker("Sort by", selection: Binding(
                            get: { sort },
                            set: { chosen in withAnimation(snappy) { sortRaw = chosen.rawValue } }
                        )) {
                            ForEach(CollectionsSort.allCases) { option in
                                Label(option.title, systemImage: option.symbol).tag(option)
                            }
                        }
                        // Find 814: choosing a sort and this filter is one
                        // decision, so neither dismisses the menu. Reset
                        // keeps the default dismissal. No live count is
                        // shown in here: a menu count that might not
                        // re-render while presented would be a stale fact.
                        .menuActionDismissBehavior(.disabled)
                        Toggle(isOn: Binding(
                            get: { onlyWithPosts },
                            set: { chosen in withAnimation(snappy) { onlyWithPosts = chosen } }
                        )) {
                            Label("Only with posts", systemImage: "rectangle.stack")
                        }
                        .menuActionDismissBehavior(.disabled)
                        .accessibilityIdentifier("collections.filter.onlyWithPosts")
                        Divider()
                        Button("Reset sort and filter", systemImage: "arrow.counterclockwise") {
                            withAnimation(snappy) {
                                sortRaw = CollectionsSort.recentlyUpdated.rawValue
                                onlyWithPosts = false
                            }
                        }
                        .disabled(sort == .recentlyUpdated && !onlyWithPosts)
                    } label: {
                        Image(systemName: "arrow.up.arrow.down")
                            .frame(minWidth: ModulaLayout.minimumTouch, minHeight: ModulaLayout.minimumTouch)
                    }
                    // Find 874: sort sequence carries meaning, so this menu
                    // always reads top to bottom as written; Reset never
                    // drifts nearest the finger.
                    .menuOrder(.fixed)
                    .tint(.primary)
                    .accessibilityLabel("Sort and filter collections")
                    .accessibilityValue(sort.title)
                    .accessibilityIdentifier("collections.sort")
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Button {
                    showCreate = true
                    HapticEngine.shared.play(.contextOpen)
                } label: {
                    Image(systemName: "plus")
                }
                .accessibilityLabel("New Collection")
            }
        }
        .sheet(isPresented: $showCreate) {
            Group {
                // Shared-sheet step 5.
                ModulaSheet(sizing: .form) {
                    NavigationStack {
                        VStack(alignment: .leading, spacing: ModulaSpacing.md) {
                            if let error = app.collections.error {
                                Text(error).foregroundStyle(.red)
                            }
                            TextField("Collection name", text: $newName)
                                .focused($newNameFocused)
                                .textFieldStyle(.plain)
                                .padding(14)
                                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: ModulaRadius.tile, style: .continuous))
                            Label(app.collections.capabilities.serverCollections
                                  ? "Saved locally, synced to your account"
                                  : "Stored on this iPhone",
                                  systemImage: app.collections.capabilities.serverCollections ? "checkmark.icloud" : "iphone")
                                .font(.subheadline.weight(.semibold))
                            Text(app.collections.capabilities.serverCollections
                                 ? "If you’re offline, the collection is queued and replays safely after sign-in and connectivity return."
                                 : "Collections stay on this device. There isn’t a collections API, so they aren’t synced.")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                            Spacer(minLength: 0)
                        }
                        .padding(20)
                        // Find 786: automatic priority only — the sheet
                        // opens ready to type without an onAppear grab,
                        // and reading-first screens declare nothing.
                        .defaultFocus($newNameFocused, true)
                        .modulaCanvas()
                        .navigationTitle("New Collection")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Cancel") { showCreate = false }
                            }
                            ToolbarItem(placement: .confirmationAction) {
                                Button("Create") {
                                    guard app.collections.create(name: newName) != nil else { return }
                                    newName = ""
                                    showCreate = false
                                    HapticEngine.shared.play(.confirmation)
                                }
                                .buttonStyle(.modulaPrimary)
                                .tint(Color(hex: "#D66056"))
                                .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            }
                        }
                    }
                }
            }
            .modulaSheetStyle()
        }
        .confirmationDialog(
            pendingDelete.map { "Delete “\($0.name)”?" } ?? "Delete collection?",
            isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }),
            titleVisibility: .visible
        ) {
            Button("Delete Collection", role: .destructive) {
                if let collection = pendingDelete { app.collections.delete(id: collection.id) }
                pendingDelete = nil
            }
            Button("Cancel", role: .cancel) { pendingDelete = nil }
        } message: {
            Text("The saved posts themselves aren’t deleted.")
        }
        .modulaCanvas()
        .accessibilityIdentifier("collections.root")
    }

    private func emptyStateMessage(_ state: CollectionsListPresentation.EmptyState) -> String {
        switch state {
        case .noNameMatch:
            "No collections match “\(trimmedQuery)”."
        case .matchesHiddenByFilter:
            "Collections matching “\(trimmedQuery)” have no posts yet, so “Only with posts” is hiding them."
        case .allHiddenByFilter:
            "None of your collections have posts yet."
        }
    }

    private var clearSearchButton: some View {
        Button("Clear search") {
            withAnimation(snappy) { query = "" }
            HapticEngine.shared.play(.selection)
        }
        .font(.subheadline.weight(.semibold))
        .frame(minHeight: ModulaLayout.minimumTouch)
        .accessibilityIdentifier("collections.search.clear")
    }

    private var showAllCollectionsButton: some View {
        Button("Show all collections") {
            withAnimation(snappy) { onlyWithPosts = false }
            HapticEngine.shared.play(.selection)
        }
        .font(.subheadline.weight(.semibold))
        .frame(minHeight: ModulaLayout.minimumTouch)
        .accessibilityIdentifier("collections.filter.clear")
    }

    /// Swipe-to-delete asks first; deleting a collection can't be undone.
    /// Offsets index the rows on screen, so they resolve against the
    /// searched and sorted list, never the store's own order.
    private func delete(at offsets: IndexSet) {
        let deletable = visibleCollections.filter { !$0.isDefault }
        guard let index = offsets.first, index < deletable.count else { return }
        pendingDelete = deletable[index]
        HapticEngine.shared.play(.warning)
    }
}

struct CollectionDetailView: View {
    let collectionID: String
    /// True when this is a tab inside the identity page rather than a
    /// pushed screen. An embedded collection owns no navigation chrome:
    /// its toolbar pencil used to merge into the identity toolbar (eating
    /// the owner's name) and summon a "Rename Collection" dialog with no
    /// collection anywhere on screen. Renaming stays in Collections.
    var embedded = false
    @Environment(AppEnvironment.self) private var app
    @State private var posts: [SocialPostID: SocialPost] = [:]
    @State private var unavailable: Set<SocialPostID> = []
    @State private var failedToLoad: Set<SocialPostID> = []
    @State private var showRename = false
    /// Find 857: removal asks first, from the swipe and the menu alike.
    @State private var pendingRemoveID: SocialPostID?
    @State private var renameName = ""

    var body: some View {
        Group {
            if let collection = app.collections.collections.first(where: { $0.id == collectionID }) {
                List {
                    Section {
                        Text(detailDescription(collection))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        // Find 828: confirmed facts as real label/value
                        // rows, spoken as label and value — never a dash
                        // standing in for something unknown.
                        LabeledContent("Posts", value: "\(collection.itemIDs.count)")
                            .accessibilityLabel("Posts")
                            .accessibilityValue("\(collection.itemIDs.count)")
                        LabeledContent("Updated") {
                            Text(collection.updatedAt, format: .dateTime.day().month().year())
                        }
                        .accessibilityLabel("Updated")
                        .accessibilityValue(collection.updatedAt.formatted(date: .long, time: .omitted))
                    }
                    if app.collections.capabilities.serverCollections, collection.syncState == .conflict {
                        Section("Sync conflict") {
                            Text("This collection changed on another device. The local cache has not overwritten it.")
                                .foregroundStyle(.secondary)
                            Button("Use Server Collection") {
                                Task { await app.collections.resolveConflictUsingServer(id: collection.id) }
                            }
                        }
                    }
                    Section("Posts") {
                        if collection.itemIDs.isEmpty {
                            Text("No posts yet. Save a post to this collection from its … menu.")
                                .foregroundStyle(.secondary)
                        } else {
                            // Render the saved posts instead of their raw IDs.
                            ForEach(collection.itemIDs, id: \.self) { id in
                                row(for: id)
                            }
                            // Find 857: no onDelete here — its full swipe would bypass the confirmation the row asks for.
                        }
                    }
                }
                .modulaSoftScrollEdge()
                .modulaCanvas()
                .frame(minHeight: embedded ? 360 : nil)
                .navigationTitle(embedded ? "" : collection.name)
                .toolbar {
                    // Find 800: the system title names this real collection
                    // and carries its rename. The visible pencil stays, so
                    // the title menu is never the only way in.
                    if !embedded, !collection.isDefault {
                        ToolbarTitleMenu {
                            Button("Rename Collection", systemImage: "pencil") {
                                renameName = collection.name
                                showRename = true
                            }
                        }
                        ToolbarItem(placement: .primaryAction) {
                            Button("Rename", systemImage: "pencil") {
                                renameName = collection.name
                                showRename = true
                            }
                        }
                    }
                }
                .alert("Rename “\(collection.name)”?", isPresented: $showRename) {
                    TextField("Collection name", text: $renameName)
                    Button("Cancel", role: .cancel) {}
                    Button("Save") { app.collections.rename(id: collection.id, name: renameName) }
                        .disabled(renameName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } message: {
                    Text(app.collections.capabilities.serverCollections
                         ? "The new name syncs to your Modula account."
                         : "The name is saved on this iPhone.")
                }
                .confirmationDialog(
                    "Remove this post from the collection?",
                    isPresented: Binding(get: { pendingRemoveID != nil },
                                         set: { if !$0 { pendingRemoveID = nil } }),
                    titleVisibility: .visible
                ) {
                    Button("Remove from Collection", role: .destructive) {
                        if let id = pendingRemoveID {
                            app.collections.remove(postID: id, from: collection.id)
                            HapticEngine.shared.play(.warning)
                        }
                        pendingRemoveID = nil
                    }
                    Button("Cancel", role: .cancel) { pendingRemoveID = nil }
                } message: {
                    Text("This only removes it from this collection. It does not delete the post.")
                }
                .task(id: collection.itemIDs) { await loadPosts(collection.itemIDs) }
                // Enhancements-50: pull to re-fetch every saved post from Greenfield.
                .modulaRefreshable {
                    if await app.collections.capabilities.serverCollections {
                        await app.collections.refresh()
                    }
                    await MainActor.run {
                        unavailable.removeAll()
                        failedToLoad.removeAll()
                        posts.removeAll()
                    }
                    await loadPosts(collection.itemIDs)
                }
            } else {
                ModulaEmptyState(title: "Collection", message: "This collection is no longer available.", symbol: "rectangle.stack")
            }
        }
        .accessibilityIdentifier("collections.detail")
    }

    @ViewBuilder
    private func row(for id: SocialPostID) -> some View {
        if let post = posts[id] {
            let resolved = app.posts.resolved(post)
            Button {
                app.navigation.push(.post(resolved.id, .root))
                HapticEngine.shared.play(.navigation)
            } label: {
                HStack(alignment: .top, spacing: ModulaSpacing.sm) {
                    if let author = resolved.author {
                        ModulaAvatar(initials: author.initials, url: author.avatarURL, size: 36)
                            .accessibilityHidden(true)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(resolved.author?.displayName ?? "Post")
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(1)
                            Text(ActivityRelativeTime.string(from: resolved.createdAt))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if let text = resolved.text, !text.isEmpty {
                            Text(ModulaRichText.attributed(text, revealSpoilers: false))
                                .font(.subheadline)
                                .foregroundStyle(.primary)
                                .lineLimit(3)
                        } else if !resolved.media.isEmpty {
                            Label("Photo or video", systemImage: "photo")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .frame(minHeight: ModulaLayout.minimumTouch)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityHint("Opens the post")
            .accessibilityIdentifier("collections.post.\(id)")
            // Enhancements-50: long-press and swipe shortcuts for the two real row actions.
            .contextMenu {
                Button("Open Post", systemImage: "arrow.up.forward.square") {
                    app.navigation.push(.post(resolved.id, .root))
                }
                Button("Remove from Collection", systemImage: "minus.circle", role: .destructive) {
                    pendingRemoveID = id
                }
            }
            // Find 857: full swipe is only for reversible actions. This
            // removal has no undo, so the swipe reveals and then asks.
            .swipeActions(edge: .leading, allowsFullSwipe: false) {
                Button("Remove", systemImage: "minus.circle", role: .destructive) {
                    pendingRemoveID = id
                }
                .tint(ModulaSwipeTint.red.color)
            }
        } else if unavailable.contains(id) {
            // No retained text or author: access was revoked or the post
            // is gone, so the tombstone carries nothing of it. It can
            // still be removed: a post that is gone must not be stuck in
            // the collection for ever (find 857).
            confirmedRemovalRow(id) {
                Label("This post is no longer available", systemImage: "exclamationmark.bubble")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(minHeight: ModulaLayout.minimumTouch)
                    .accessibilityIdentifier("collections.post.unavailable.\(id)")
            }
        } else if failedToLoad.contains(id) {
            confirmedRemovalRow(id) {
                Label("Couldn't load this post. Pull to try again.", systemImage: "wifi.exclamationmark")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(minHeight: ModulaLayout.minimumTouch)
                    .accessibilityIdentifier("collections.post.failed.\(id)")
            }
        } else {
            confirmedRemovalRow(id) {
                ModulaSkeletonRow()
                    .frame(minHeight: ModulaLayout.minimumTouch)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("Loading post")
            }
        }
    }

    /// Find 857: the same reveal-then-confirm removal the loaded row has,
    /// for rows with no post to open. No onDelete and no full swipe, so
    /// nothing bypasses the confirmation.
    private func confirmedRemovalRow<Content: View>(
        _ id: SocialPostID,
        @ViewBuilder content: () -> Content
    ) -> some View {
        content()
            .contextMenu {
                Button("Remove from Collection", systemImage: "minus.circle", role: .destructive) {
                    pendingRemoveID = id
                }
            }
            .swipeActions(edge: .leading, allowsFullSwipe: false) {
                Button("Remove", systemImage: "minus.circle", role: .destructive) {
                    pendingRemoveID = id
                }
                .tint(ModulaSwipeTint.red.color)
            }
    }

    /// Enhancements-50: fetch in parallel batches of 4 instead of one-by-one.
    private func loadPosts(_ ids: [SocialPostID]) async {
        let pending = ids.filter { posts[$0] == nil && !unavailable.contains($0) && !failedToLoad.contains($0) }
        var index = 0
        while index < pending.count {
            guard !Task.isCancelled else { return }
            let batch = Array(pending[index..<min(index + 4, pending.count)])
            index += batch.count
            let fetches = batch.map { id in
                Task { @MainActor () -> (SocialPostID, SocialPost?, Bool) in
                    do { return (id, try await app.postActions.loadPost(id: id), false) }
                    catch { return (id, nil, SavedPostLoadFailure.isUnavailable(error)) }
                }
            }
            for fetch in fetches {
                let (id, post, gone) = await fetch.value
                if let post {
                    posts[id] = post
                } else if !Task.isCancelled {
                    if gone { unavailable.insert(id) } else { failedToLoad.insert(id) }
                }
            }
        }
    }

    private func detailDescription(_ collection: ModulaCollection) -> String {
        guard app.collections.capabilities.serverCollections else {
            return collection.storage == .local
                ? "Saved on this iPhone only."
                : "Collections stay on this iPhone. They aren’t synced."
        }
        if collection.isDefault { return "Your existing Saved posts remain server-backed." }
        return syncDescription(collection.syncState)
    }

    private func syncDescription(_ state: CollectionSyncState) -> String {
        switch state {
        case .synced: "Synced with your Modula account."
        case .pending: "Saved locally · waiting to sync."
        case .conflict: "A newer server version needs your review."
        case .failed: "The last sync failed. Pull to retry."
        case .localOnly: "Stored in the private on-device cache."
        }
    }
}

struct CollectionCard: View {
    let collection: ModulaCollection
    var itemCountOverride: Int? = nil
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        HStack(spacing: ModulaSpacing.sm) {
            Image(systemName: collection.isDefault ? "bookmark.fill" : "rectangle.stack")
                .font(.body.weight(.semibold))
                .foregroundStyle(Color(hex: "#D66056"))
                .frame(width: 36, height: 36)
                .background(Color(hex: "#D66056").opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
                Text(collection.name)
                    .font(.body.weight(.semibold))
                Text("\(itemCount) \(itemCount == 1 ? "item" : "items") · \(status)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(collection.isDefault ? "Smart Collection" : "My Collection")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(Color(hex: "#D66056"))
                    .padding(.horizontal, ModulaSpacing.xs)
                    .padding(.vertical, 3)
                    .background(Color(hex: "#D66056").opacity(0.12), in: Capsule())
            }
            Spacer()
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(collection.name), \(itemCount) saved items, \(status)")
    }

    private var itemCount: Int { itemCountOverride ?? collection.itemCount }

    private var status: String {
        if !app.collections.capabilities.serverCollections {
            return collection.storage == .local ? "On This Device" : "On your account"
        }
        if collection.isDefault { return "Saved" }
        return switch collection.syncState {
        case .synced: "Synced"
        case .pending: "Waiting to sync"
        case .conflict: "Conflict"
        case .failed: "Sync failed"
        case .localOnly: "On this device"
        }
    }
}

struct CollectionPicker: View {
    let postID: String
    var onDone: (() -> Void)?
    @Environment(AppEnvironment.self) private var app
    @State private var newName = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if let error = app.collections.error { Text(error).foregroundStyle(.red) }
                Section("Collections") {
                    ForEach(app.collections.collections.filter { !$0.isDefault }) { collection in
                        Button {
                            guard app.collections.add(postID: postID, to: collection.id) else { return }
                            HapticEngine.shared.play(.confirmation)
                            onDone?()
                            dismiss()
                        } label: {
                            CollectionCard(collection: collection)
                        }
                    }
                }
                Section("New Collection") {
                    HStack {
                        TextField("Name", text: $newName)
                        Button("Add") {
                            if let created = app.collections.create(name: newName) {
                                guard app.collections.add(postID: postID, to: created.id) else { return }
                                newName = ""
                                HapticEngine.shared.play(.confirmation)
                                onDone?()
                                dismiss()
                            }
                        }
                        .disabled(newName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                    Text("Saved locally and synced to your account")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .modulaSoftScrollEdge()
            .task { await app.collections.refresh() }
            .navigationTitle("Save to Collection")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
        }
        .accessibilityIdentifier("collections.picker")
    }
}


private extension View {
    @ViewBuilder
    func refreshableIf(_ enabled: Bool, action: @escaping @Sendable () async -> Void) -> some View {
        if enabled {
            self.refreshable(action: action)
        } else {
            self
        }
    }
}

#if DEBUG
struct CollectionDraftSyncDeveloperEntry: View {
    @State private var enabled = CollectionDraftSyncFeatureFlags.isEnabled

    var body: some View {
        Toggle("Collection and draft server sync", isOn: $enabled)
            .onChange(of: enabled) { _, value in
                CollectionDraftSyncFeatureFlags.setEnabled(value)
            }
            .accessibilityIdentifier("developer.collections.drafts.sync.toggle")
    }
}
#endif
