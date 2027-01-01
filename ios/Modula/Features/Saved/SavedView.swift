import SwiftUI
import UIKit

/// Find 859: one mutually exclusive scope for this bounded, already-loaded
/// list. Typed words stay the query; the scope only says where they may
/// match. The full-body Search panel is untouched.
enum SavedSearchScope: String, CaseIterable, Identifiable {
    case all, text, people
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: "All"
        case .text: "Text"
        case .people: "People"
        }
    }
}

/// Pure list tools for finds 692, 698 and 859, so the rules are testable
/// without a screen. Everything works on posts already loaded for this
/// identity; nothing here fetches, ranks or invents a post.
enum SavedListTools {
    static func matches(query: String, scope: SavedSearchScope,
                        text: String?, displayName: String?, handle: String?) -> Bool {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return true }
        let inText = (text ?? "").localizedCaseInsensitiveContains(q)
        let handleQuery = q.hasPrefix("@") ? String(q.dropFirst()) : q
        let inPeople = (displayName ?? "").localizedCaseInsensitiveContains(q)
            || (!handleQuery.isEmpty && (handle ?? "").localizedCaseInsensitiveContains(handleQuery))
        switch scope {
        case .all: return inText || inPeople
        case .text: return inText
        case .people: return inPeople
        }
    }

    /// Find 692: filter first, then shuffle what is actually shown. The
    /// caller supplies the random number; a reroll never hands back the
    /// post already on screen while another shown post exists.
    static func pick(from ids: [String], avoiding current: String?, random: Int) -> String? {
        let pool = ids.count > 1 ? ids.filter { $0 != current } : ids
        guard !pool.isEmpty else { return nil }
        return pool[abs(random % pool.count)]
    }

    /// Find 698: a selection can only ever name posts still loaded.
    static func reconciled(_ selection: Set<String>, loadedIDs: [String]) -> Set<String> {
        selection.intersection(Set(loadedIDs))
    }
}

struct SavedView: View {
    var section: SavedSection = .root
    @Environment(AppEnvironment.self) private var app
    @State private var query = ""
    @State private var searchScope: SavedSearchScope = .all
    /// Find 698: Set-based selection over stable post ids. Local folder
    /// moves are the only bulk action — reversible, on this iPhone, and
    /// never a bulk unsave.
    @State private var isSelecting = false
    @State private var selectedIDs: Set<String> = []
    @State private var pickedPost: SocialPost?
    @State private var folder: String?
    @State private var newFolderFor: String?? = nil
    @State private var newFolderName = ""
    @State private var renaming: String?
    @State private var renameError: String?
    @AppStorage("saved.sort.oldestFirst") private var oldestFirst = false
    /// Round 51: only saved posts with photos or videos.
    @AppStorage("saved.mediaOnly") private var mediaOnly = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Liquid header progress, read only by the header: a scroll frame
    /// never re-renders this list or recomputes its filtered posts.
    @State private var liquidHeader = LiquidCollapsingHeaderState()
    @ScaledMetric(relativeTo: .headline) private var liquidTitleHeight: CGFloat = 46
    @ScaledMetric(relativeTo: .subheadline) private var liquidSummaryHeight: CGFloat = 64
    private var folders: SavedFolderStore { SavedFolderStore.shared }
    /// Reduce Motion: every Saved animation goes through these.
    private var snappy: Animation? { reduceMotion ? nil : .snappy }
    private var chipSpring: Animation? { reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.82) }

    /// The folder a rename would collide with, if any, so the alert can
    /// refuse it in words before anything is saved.
    private var renameCollision: String? {
        guard let renaming else { return nil }
        return SavedFolderStore.collidingFolder(folders: folders.folders, renaming: renaming, to: newFolderName)
    }

    var body: some View {
        Group {
            if showsPosts, app.saved.backendListOpen {
                ModulaEmptyState(
                    title: "Saved",
                    message: "Saved posts aren’t available from this account yet.",
                    symbol: "bookmark"
                )
            } else if showsPosts, (!app.saved.loaded || app.saved.loading) && app.saved.posts.isEmpty {
                ScrollView {
                    VStack(spacing: 14) {
                        ForEach(0..<3, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .fill(Color.primary.opacity(0.06))
                                .frame(height: 92)
                        }
                    }
                    .padding(.horizontal, 16)
                    .redacted(reason: .placeholder)
                }
                .scrollDisabled(true)
                .accessibilityLabel("Loading saved posts")
            } else if showsPosts, let error = app.saved.error, app.saved.posts.isEmpty {
                ModulaErrorState(message: error) {
                    Task { await app.saved.load(force: true) }
                }
            } else {
                savedList
            }
        }
        .modulaCanvas()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("saved.root")
        .task {
            await app.saved.load()
            // Find 60: real count and folder state, after the load.
            ModulaTips.savedObserved(postCount: app.saved.posts.count, hasFolder: !folders.folders.isEmpty)
        }
        .modulaRefreshable { await app.saved.load(force: true) }
    }

    private var showsPosts: Bool { section == .root || section == .posts }
    private var showsModules: Bool { section == .root || section == .modules }
    private var showsLinks: Bool { section == .root || section == .links }

    private var savedList: some View {
        List {
            Section {
                Text("Saved posts load from your account. Modules and links can’t be saved yet.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                // Inside this section, so an ineligible tip leaves no empty group.
                if showsPosts, !app.saved.posts.isEmpty { ModulaTipView(tip: SavedFoldersTip()) }
            }
            if showsPosts, !app.saved.posts.isEmpty { folderRail }
            if showsPosts { postsSection }
            if showsModules { unavailableSection("Modules", "Saved modules aren’t available. There’s no saved-modules route.") }
            if showsLinks { unavailableSection("Links & Media", "Saved links aren’t available. There’s no saved-links route.") }
        }
        .listStyle(.insetGrouped)
        .modulaSoftScrollEdge()
        // The liquid summary is an overlay over a fixed reserved height
        // (the Discover header pattern), so the collapse cannot feed back
        // into the inset. The List, its search, its sort Menu in the
        // navigation bar, the folder rail and every row action are exactly
        // what they were; no control lives in the collapsing zone.
        .contentMargins(.top, showsLiquidHeader
            ? LiquidCollapsingHeader.reservedHeight(titleHeight: liquidTitleHeight, summaryHeight: liquidSummaryHeight)
            : 0, for: .scrollContent)
        .liquidCollapsingHeaderScroll(state: liquidHeader, preferredDistance: liquidPreferredDistance)
        .overlay(alignment: .top) {
            if showsLiquidHeader {
                LiquidCollapsingHeader(
                    state: liquidHeader,
                    title: "Your saved posts",
                    symbol: "bookmark.fill",
                    summary: Self.liquidSummary(postCount: app.saved.posts.count, hasMore: app.saved.hasMore,
                                                folderCount: folders.folders.count),
                    compact: Self.liquidCompact(postCount: app.saved.posts.count, hasMore: app.saved.hasMore),
                    titleHeight: liquidTitleHeight,
                    summaryHeight: liquidSummaryHeight
                )
            }
        }
        // Local filter over the loaded saved posts (text and author), no extra requests.
        .searchable(text: $query, prompt: "Search saved posts")
        .searchScopes($searchScope) {
            ForEach(SavedSearchScope.allCases) { scope in
                Text(scope.title).tag(scope)
            }
        }
        // Find 739: a search list gives the keyboard up as soon as it scrolls.
        .scrollDismissesKeyboard(.immediately)
        .onChange(of: app.saved.posts.map(\.id)) { _, loaded in
            selectedIDs = SavedListTools.reconciled(selectedIDs, loadedIDs: loaded)
        }
        .safeAreaInset(edge: .bottom) {
            if isSelecting { selectionBar }
        }
        .sheet(item: $pickedPost) { post in
            Group {
                ModulaSheet(sizing: .full) {
                    pickSheet(post)
                }
            }
            .modulaSheetStyle()
        }
        .toolbar {
            if showsPosts, !app.saved.posts.isEmpty {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(isSelecting ? "Done" : "Select") {
                        withAnimation(snappy) {
                            isSelecting.toggle()
                            if !isSelecting { selectedIDs.removeAll() }
                        }
                    }
                    .accessibilityIdentifier("saved.select")
                }
            }
            if showsPosts, app.saved.posts.count > 1, !isSelecting {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Picker("Order", selection: Binding(get: { oldestFirst }, set: { v in withAnimation(snappy) { oldestFirst = v } })) {
                            Label("Newest First", systemImage: "arrow.down").tag(false)
                            Label("Oldest First", systemImage: "arrow.up").tag(true)
                        }
                    } label: {
                        Image(systemName: "arrow.up.arrow.down")
                    }
                    .tint(.primary)
                    .accessibilityLabel("Sort saved posts")
                    .accessibilityIdentifier("saved.sort")
                }
            }
        }
        .alert(renaming == nil ? "New Folder" : "Rename Folder", isPresented: Binding(
            get: { newFolderFor != nil || renaming != nil },
            set: { if !$0 { newFolderFor = nil; renaming = nil } }
        )) {
            TextField("Folder name", text: $newFolderName)
            Button(renaming == nil ? "Create" : "Save") {
                let name = newFolderName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { return }
                if let old = renaming {
                    // The selection follows only a rename that really
                    // happened. Before this, a refused rename still moved
                    // the selection to a folder that did not exist and
                    // played the success haptic.
                    var outcome: SavedFolderRenameOutcome?
                    withAnimation(snappy) { outcome = folders.rename(old, to: name) }
                    switch outcome {
                    case .renamed(let renamed, _, _):
                        if folder == old { folder = renamed }
                        HapticEngine.shared.play(.success)
                        newFolderName = ""
                    case .collision(let existing):
                        renameError = "“\(existing)” is already a folder. Choose a different name."
                        HapticEngine.shared.play(.warning)
                    case .invalid, .missing, nil:
                        renameError = "That folder could not be renamed."
                        HapticEngine.shared.play(.warning)
                    }
                } else {
                    withAnimation(snappy) {
                        folders.create(name)
                        ModulaTips.savedFolderCreated()
                        if case .some(.some(let postID)) = newFolderFor { folders.assign(postID, to: name) }
                    }
                    HapticEngine.shared.play(.success)
                    newFolderName = ""
                }
            }
            .disabled(newFolderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || renameCollision != nil)
            Button("Cancel", role: .cancel) { newFolderName = "" }
        } message: {
            if let renameCollision {
                Text("“\(renameCollision)” is already a folder. Choose a different name.")
            } else {
                Text("Folders are kept on this iPhone.")
            }
        }
        .alert("Folder not renamed", isPresented: Binding(
            get: { renameError != nil },
            set: { if !$0 { renameError = nil } }
        )) {
            Button("OK", role: .cancel) { renameError = nil }
        } message: {
            Text(renameError ?? "")
        }
    }

    /// Only a real, loaded saved-posts list gets the summary. Empty,
    /// loading, failed and the modules/links sections keep their own
    /// states, and a list too short to scroll keeps the summary expanded
    /// (the header policy, not a count guessed here).
    private var showsLiquidHeader: Bool { showsPosts && !app.saved.posts.isEmpty }

    private var liquidPreferredDistance: CGFloat {
        let reserved = LiquidCollapsingHeader.reservedHeight(
            titleHeight: liquidTitleHeight, summaryHeight: liquidSummaryHeight)
        return min(max(reserved - liquidTitleHeight, 96), 160)
    }

    /// The count is the posts actually loaded: while another page exists
    /// it says so, never presenting a page as the whole library. It is
    /// not the folder, media or search filter, and never names one.
    static func liquidSummary(postCount: Int, hasMore: Bool, folderCount: Int) -> String {
        let posts = hasMore
            ? "\(postCount) saved \(postCount == 1 ? "post" : "posts") loaded so far, with more available"
            : "\(postCount) saved \(postCount == 1 ? "post" : "posts")"
        let folders = folderCount == 0
            ? "No folders yet."
            : "\(folderCount) \(folderCount == 1 ? "folder" : "folders") on this iPhone."
        return "\(posts). \(folders)"
    }

    static func liquidCompact(postCount: Int, hasMore: Bool) -> String {
        hasMore ? "\(postCount) loaded" : "\(postCount) \(postCount == 1 ? "post" : "posts")"
    }

    /// Bookmark folders (on this iPhone; the saved-posts API has no folders).
    private var folderRail: some View {
        Section {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    // Speed: all folder counts in one pass over the saved posts (was one pass per folder).
                    let counts = SavedFolderStore.counts(of: app.saved.posts.map(\.id), assignments: folders.assignments)
                    folderChip(nil, title: "All", count: app.saved.posts.count)
                    // Round 51: a media filter that combines with any folder.
                    ModulaChip(title: "Media", selected: mediaOnly, symbol: "photo.on.rectangle", size: .regular) {
                        withAnimation(chipSpring) { mediaOnly.toggle() }
                        HapticEngine.shared.play(.selection)
                    }
                    .accessibilityHint("Shows only saved posts with photos or videos")
                    .accessibilityIdentifier("saved.filter.media")
                    ForEach(folders.folders, id: \.self) { name in
                        folderChip(name, title: name, count: counts[name] ?? 0)
                            .contextMenu {
                                Button("Rename", systemImage: "pencil") { newFolderName = name; renaming = name }
                                Button("Delete Folder", systemImage: "trash", role: .destructive) {
                                    withAnimation(snappy) { folders.delete(name); if folder == name { folder = nil } }
                                }
                            }
                            .transition(.scale(scale: 0.8).combined(with: .opacity))
                    }
                    Button { newFolderName = ""; newFolderFor = .some(nil) } label: {
                        Label("New Folder", systemImage: "folder.badge.plus")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 12).frame(minHeight: 36)
                            .modulaGlass(in: Capsule(), interactive: true)
                    }
                    .buttonStyle(ModulaPressStyle(scale: 0.95, haptic: .selection))
                    .accessibilityIdentifier("saved.folder.new")
                }
                .padding(.vertical, 2)
                .animation(chipSpring, value: folders.folders)
            }
            .scrollClipDisabled()
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            // Rename was long-press only. The selected folder gets a
            // visible tap as well, so VoiceOver and Switch Control can
            // reach it without a context menu.
            if let folder, folders.folders.contains(folder) {
                Button {
                    newFolderName = folder
                    renaming = folder
                } label: {
                    Label("Rename “\(folder)”", systemImage: "pencil")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: ModulaLayout.minimumTouch, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .accessibilityHint("Renames this folder and keeps its saved posts in it")
                .accessibilityIdentifier("saved.folder.rename")
            }
        }
    }

    /// Round 51: the shared ModulaChip (this was a hand-built copy of it), count in the title.
    private func folderChip(_ name: String?, title: String, count: Int) -> some View {
        let on = folder == name
        return ModulaChip(title: "\(title) \(count)", selected: on,
                          symbol: name == nil ? "bookmark.fill" : (on ? "folder.fill" : "folder"), size: .regular) {
            withAnimation(chipSpring) { folder = name }
            HapticEngine.shared.play(.selection)
        }
        .accessibilityLabel("\(title), \(count) \(count == 1 ? "post" : "posts")")
        .accessibilityIdentifier("saved.folder.\(name ?? "all")")
    }

    /// Round 51 speed: each post is resolved once here (search resolved every post, then the list
    /// resolved each again); rows receive the resolved post.
    private var filteredPosts: [SocialPost] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var base = folder.map { f in app.saved.posts.filter { folders.folder(of: $0.id) == f } } ?? app.saved.posts
        if oldestFirst { base.reverse() }
        var resolved = base.map { app.posts.resolved($0) }
        if mediaOnly { resolved = resolved.filter { !$0.media.isEmpty } }
        guard !q.isEmpty else { return resolved }
        return resolved.filter { p in
            SavedListTools.matches(query: q, scope: searchScope, text: p.text,
                                   displayName: p.author?.displayName, handle: p.author?.handle)
        }
    }

    private var postsSection: some View {
        Section {
            if app.saved.posts.isEmpty && app.saved.loaded {
                Text("Bookmark a post and it will show up here.")
                    .foregroundStyle(.secondary)
            } else {
                let shown = filteredPosts
                if shown.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(emptyFilteredMessage)
                            .foregroundStyle(.secondary)
                        // Search, media and a folder can combine to empty;
                        // one tap removes all three. Sort is not a filter
                        // and stays as chosen.
                        if Self.hasActiveFilters(query: query, mediaOnly: mediaOnly, folder: folder) {
                            Button("Clear filters") {
                                withAnimation(snappy) {
                                    query = ""
                                    mediaOnly = false
                                    folder = nil
                                }
                                HapticEngine.shared.play(.selection)
                            }
                            .font(.subheadline.weight(.semibold))
                            .frame(minHeight: ModulaLayout.minimumTouch)
                            .accessibilityHint("Removes the search, media and folder filters")
                            .accessibilityIdentifier("saved.filters.clear")
                        }
                    }
                }
                if shown.count > 1, !isSelecting {
                    Button {
                        pickPost(from: shown, avoiding: nil)
                    } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Pick for me").font(.subheadline.weight(.semibold))
                                Text("One of the \(shown.count) posts shown here\(app.saved.hasMore ? ", from those loaded so far" : "")")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: "shuffle")
                        }
                        .frame(maxWidth: .infinity, minHeight: ModulaLayout.minimumTouch, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .hoverEffect(.highlight)
                    .accessibilityHint("Chooses one saved post at random from the posts shown")
                    .accessibilityIdentifier("saved.pickForMe")
                }
                ForEach(Array(shown.enumerated()), id: \.element.id) { index, post in
                    SavedPostRow(post: post, folder: folders.folder(of: post.id), folders: folders.folders,
                                 isSelecting: isSelecting, isSelected: selectedIDs.contains(post.id),
                                 onToggleSelection: {
                                     withAnimation(snappy) {
                                         if selectedIDs.contains(post.id) { selectedIDs.remove(post.id) }
                                         else { selectedIDs.insert(post.id) }
                                     }
                                     HapticEngine.shared.play(.selection)
                                 }, onMove: { target in
                        withAnimation(snappy) { folders.assign(post.id, to: target) }
                        HapticEngine.shared.play(.success)
                    }, onNewFolder: {
                        newFolderName = ""; newFolderFor = .some(post.id)
                    }) {
                        unsaveWithUndo(post)
                    }
                    // Light stagger for the first screenful only (none under Reduce Motion).
                    .modulaAppear(delay: reduceMotion ? 0 : Double(min(index, 8)) * 0.03)
                }
                switch SavedPageFooter.resolve(hasMore: app.saved.hasMore, pageError: app.saved.pageError, searching: !query.isEmpty) {
                case .none:
                    EmptyView()
                case .loading:
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        // Keyed on the cursor and the last finished
                        // first-page load: a page that lands moves the
                        // cursor, and a footer that appeared during a
                        // pull-to-refresh (its task no-opped while the load
                        // was in flight) asks again when the refresh lands,
                        // even on the same cursor. Never keyed on `loading`
                        // itself — that would cancel the request this task
                        // just started.
                        .task(id: app.saved.pageFooterTaskKey) { await app.saved.loadMore() }
                case .retry(let message):
                    VStack(alignment: .leading, spacing: 8) {
                        Text(message).font(.footnote).foregroundStyle(.red)
                        Button("Try again") { Task { await app.saved.retryPage() } }
                            .font(.subheadline.weight(.semibold))
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("saved.page.retry")
                    }
                }
            }
        } header: {
            HStack {
                Text("Posts")
                Spacer()
                Text(app.saved.posts.isEmpty ? "None yet" : "\(app.saved.posts.count) \(app.saved.posts.count == 1 ? "item" : "items")")
            }
        }
    }

    private var emptyFilteredMessage: String {
        Self.emptyMessage(query: query, mediaOnly: mediaOnly, folder: folder)
    }

    static func hasActiveFilters(query: String, mediaOnly: Bool, folder: String?) -> Bool {
        !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || mediaOnly || folder != nil
    }

    static func emptyMessage(query: String, mediaOnly: Bool, folder: String?) -> String {
        if !query.isEmpty { return "No saved posts match “\(query)”." }
        if mediaOnly {
            return folder.map { "No photos or videos in “\($0)” yet." } ?? "No saved posts with photos or videos yet."
        }
        return "Nothing in “\(folder ?? "")” yet. Long-press a saved post to move it here."
    }

    private func pickPost(from shown: [SocialPost], avoiding current: String?) {
        guard let id = SavedListTools.pick(from: shown.map(\.id), avoiding: current,
                                           random: Int.random(in: 0..<Int.max)),
              let post = shown.first(where: { $0.id == id }) else { return }
        pickedPost = post
        HapticEngine.shared.play(.selection)
    }

    /// Find 692: the picked post itself, with a reroll over the same shown
    /// set. No paid placement can enter: the pool is the person's own
    /// loaded, filtered saved posts and nothing else.
    private func pickSheet(_ post: SocialPost) -> some View {
        ModulaSheet(sizing: .form) {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                Text(post.author?.displayName ?? "Post")
                    .font(.headline)
                Text(ModulaRichText.attributed(
                    (post.text?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
                        ?? (post.media.isEmpty ? "Saved post" : "Photo or video"),
                    revealSpoilers: false))
                    .font(.body)
                Text(ActivityRelativeTime.string(from: post.createdAt))
                    .font(.footnote).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Button("Open post") {
                    pickedPost = nil
                    app.postActions.ingest(post)
                    app.navigation.open(.post(post.id, .root))
                }
                .font(.body.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 50)
                .modulaPrimaryCTA()
                .accessibilityIdentifier("saved.pick.open")
                Button("Pick another") { pickPost(from: filteredPosts, avoiding: post.id) }
                    .frame(maxWidth: .infinity, minHeight: ModulaLayout.minimumTouch)
                    .accessibilityIdentifier("saved.pick.another")
            }
            .padding(20)
            .modulaCanvas()
            .navigationTitle("Pick for me")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { pickedPost = nil }
                }
            }
        }
        }
        .modulaSheetStyle()
    }

    /// Find 698 + 754: the real selected count rolls in the direction it
    /// moved (instant under Reduce Motion), and the one bulk action is a
    /// reversible folder move on this iPhone.
    private var selectionBar: some View {
        HStack(spacing: 12) {
            Text("\(selectedIDs.count) selected")
                .font(.subheadline.weight(.semibold))
                .monospacedDigit()
                .contentTransition(reduceMotion ? .identity : .numericText(value: Double(selectedIDs.count)))
                .accessibilityIdentifier("saved.selection.count")
            Spacer()
            if !selectedIDs.isEmpty {
                Button("Clear") { withAnimation(snappy) { selectedIDs.removeAll() } }
                    .frame(minHeight: ModulaLayout.minimumTouch)
            }
            Menu {
                ForEach(folders.folders, id: \.self) { name in
                    Button(name, systemImage: "folder") { moveSelected(to: name) }
                }
                if folders.folders.isEmpty {
                    Text("No folders yet")
                }
                Button("Remove from Folder", systemImage: "folder.badge.minus") { moveSelected(to: nil) }
            } label: {
                Label("Move", systemImage: "folder")
                    .frame(minHeight: ModulaLayout.minimumTouch)
            }
            .disabled(selectedIDs.isEmpty)
            .accessibilityLabel("Move selected posts to a folder")
            .accessibilityIdentifier("saved.selection.move")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private func moveSelected(to target: String?) {
        let ids = SavedListTools.reconciled(selectedIDs, loadedIDs: app.saved.posts.map(\.id))
        withAnimation(snappy) {
            for id in ids { folders.assign(id, to: target) }
            selectedIDs.removeAll()
            isSelecting = false
        }
        HapticEngine.shared.play(.success)
    }

    /// Unsave, then offer Undo (puts the post back in the same spot, and in the same folder).
    private func unsaveWithUndo(_ post: SocialPost) {
        let index = app.saved.posts.firstIndex(where: { $0.id == post.id }) ?? 0
        let snapshot = app.posts.resolved(post)
        Task {
            await app.saved.unsave(postID: post.id, postActions: app.postActions)
            guard !app.saved.posts.contains(where: { $0.id == post.id }), app.postActions.capabilities.save else { return }
            ModulaToastCenter.shared.show("Removed from Saved", symbol: "bookmark.slash", actionTitle: "Undo") {
                Task {
                    if await app.saved.restore(snapshot, at: index, postActions: app.postActions) {
                        HapticEngine.shared.play(.success)
                    }
                }
            }
        }
    }

    private func unavailableSection(_ title: String, _ message: String) -> some View {
        Section {
            Text(message).foregroundStyle(.secondary)
        } header: {
            Text(title)
        }
    }

    private var title: String {
        switch section {
        case .root, .posts: "Saved"
        case .modules: "Saved Modules"
        case .links: "Saved Links"
        }
    }
}

private struct SavedPostRow: View {
    let post: SocialPost
    var folder: String? = nil
    var folders: [String] = []
    var isSelecting = false
    var isSelected = false
    var onToggleSelection: () -> Void = {}
    var onMove: (String?) -> Void = { _ in }
    var onNewFolder: () -> Void = {}
    var onUnsave: () -> Void
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        Button {
            if isSelecting {
                onToggleSelection()
            } else {
                app.postActions.ingest(post)
                app.navigation.open(.post(post.id, .root))
                HapticEngine.shared.play(.navigation)
            }
        } label: {
            HStack(alignment: .top, spacing: 12) {
                if isSelecting {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                        .accessibilityHidden(true)
                }
                if let author = post.author {
                    ModulaAvatar(initials: author.initials, url: author.avatarURL, size: 40)
                }
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(post.author?.displayName ?? "Post")
                            .font(.subheadline.weight(.semibold))
                            .fixedSize(horizontal: false, vertical: true)
                        Text(ActivityRelativeTime.string(from: post.createdAt))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 4)
                        if let folder {
                            Label(folder, systemImage: "folder.fill")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Image(systemName: "bookmark.fill")
                            .foregroundStyle(.primary)
                            .accessibilityHidden(true)
                    }
                    Text(ModulaRichText.attributed(excerpt, revealSpoilers: false))
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                        .lineLimit(3)
                        .multilineTextAlignment(.leading)
                }
            }
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
        // Find 728: an interactive row answers a trackpad pointer; the
        // text inside it is not separately interactive.
        .hoverEffect(.highlight)
        .contextMenu {
          if !isSelecting {
            Menu("Move to Folder", systemImage: "folder") {
                ForEach(folders, id: \.self) { name in
                    Button(name, systemImage: name == folder ? "checkmark" : "folder") { onMove(name) }
                }
                Button("New Folder…", systemImage: "folder.badge.plus", action: onNewFolder)
                if folder != nil {
                    Button("Remove from Folder", systemImage: "folder.badge.minus") { onMove(nil) }
                }
            }
            // The one sharing sheet; it re-checks the audience, so a
            // saved followers-only post cannot leave as a link from here.
            Button("Share", systemImage: "square.and.arrow.up") {
                app.navigation.presented = .universalShare(.post(
                    id: post.id, authorName: post.author?.displayName,
                    excerpt: post.text, hasMedia: !post.media.isEmpty))
            }
            Button("Unsave", systemImage: "bookmark.slash", role: .destructive, action: onUnsave)
          }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if !isSelecting {
                Button("Unsave", systemImage: "bookmark.slash", role: .destructive, action: onUnsave)
                .tint(ModulaSwipeTint.red.color)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelecting && isSelected ? .isSelected : [])
        .accessibilityHint(isSelecting ? "Selects or deselects this saved post" : "Opens the saved post")
    }

    private var excerpt: String {
        if let text = post.text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty { return text }
        if !post.media.isEmpty { return "Photo or video" }
        return "Saved post"
    }
}


/// What a folder rename did. A collision names the folder that already
/// holds the name, so the refusal can be said in words.
enum SavedFolderRenameOutcome: Equatable {
    case renamed(name: String, folders: [String], assignments: [String: String])
    case collision(existing: String)
    case invalid
    case missing
}

/// Bookmark folders kept on this iPhone (post id → folder name). The saved-posts API has no folders.
@MainActor @Observable
final class SavedFolderStore {
    static let shared = SavedFolderStore()
    private static let key = "saved.folders.v1"
    private struct Snapshot: Codable { var folders: [String]; var assignments: [String: String] }

    private(set) var folders: [String] = []
    private(set) var assignments: [String: String] = [:]

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let snap = try? JSONDecoder().decode(Snapshot.self, from: data) {
            folders = snap.folders; assignments = snap.assignments
        }
    }

    func folder(of postID: String) -> String? { assignments[postID] }

    /// Posts per folder among `ids`, in one pass.
    nonisolated static func counts(of ids: [String], assignments: [String: String]) -> [String: Int] {
        var result: [String: Int] = [:]
        for id in ids { if let folder = assignments[id] { result[folder, default: 0] += 1 } }
        return result
    }
    func count(in folder: String, among ids: [String]) -> Int { ids.reduce(0) { $0 + (assignments[$1] == folder ? 1 : 0) } }

    func create(_ name: String) {
        let n = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(32))
        guard !n.isEmpty, !folders.contains(where: { $0.caseInsensitiveCompare(n) == .orderedSame }) else { return }
        folders.append(n); save()
    }

    func assign(_ postID: String, to folder: String?) {
        if let folder {
            let n = String(folder.prefix(32))
            if !folders.contains(n) { folders.append(n) }
            assignments[postID] = n
        } else { assignments[postID] = nil }
        save()
    }

    /// Rename inside the already-purged `saved.folders.v1` snapshot: the
    /// folder and every assignment move together and are saved once, so a
    /// post can never point at a folder name that no longer exists.
    @discardableResult
    func rename(_ old: String, to new: String) -> SavedFolderRenameOutcome {
        let outcome = Self.renamed(folders: folders, assignments: assignments, from: old, to: new)
        if case .renamed(_, let nextFolders, let nextAssignments) = outcome {
            folders = nextFolders
            assignments = nextAssignments
            save()
        }
        return outcome
    }

    nonisolated static func normalisedFolderName(_ name: String) -> String {
        String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(32))
    }

    /// The other folder holding the proposed name, compared the same way
    /// `create` compares, after the same trim and length limit. Renaming
    /// a folder to its own name in different case is not a collision.
    nonisolated static func collidingFolder(folders: [String], renaming old: String, to new: String) -> String? {
        let name = normalisedFolderName(new)
        guard !name.isEmpty else { return nil }
        return folders.first { $0 != old && $0.caseInsensitiveCompare(name) == .orderedSame }
    }

    nonisolated static func renamed(
        folders: [String],
        assignments: [String: String],
        from old: String,
        to new: String
    ) -> SavedFolderRenameOutcome {
        let name = normalisedFolderName(new)
        guard !name.isEmpty else { return .invalid }
        guard let index = folders.firstIndex(of: old) else { return .missing }
        if let existing = collidingFolder(folders: folders, renaming: old, to: name) {
            return .collision(existing: existing)
        }
        var nextFolders = folders
        nextFolders[index] = name
        let nextAssignments = assignments.mapValues { $0 == old ? name : $0 }
        return .renamed(name: name, folders: nextFolders, assignments: nextAssignments)
    }

    func delete(_ name: String) {
        folders.removeAll { $0 == name }
        assignments = assignments.filter { $0.value != name }
        save()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(Snapshot(folders: folders, assignments: assignments)) {
            UserDefaults.standard.set(data, forKey: Self.key)
        }
    }
}
