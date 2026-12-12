import SwiftUI
import UIKit

struct SavedView: View {
    var section: SavedSection = .root
    @Environment(AppEnvironment.self) private var app
    @State private var query = ""
    @State private var folder: String?
    @State private var newFolderFor: String?? = nil
    @State private var newFolderName = ""
    @State private var renaming: String?
    @AppStorage("saved.sort.oldestFirst") private var oldestFirst = false
    /// Round 51: only saved posts with photos or videos.
    @AppStorage("saved.mediaOnly") private var mediaOnly = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var folders: SavedFolderStore { SavedFolderStore.shared }
    /// Reduce Motion: every Saved animation goes through these.
    private var snappy: Animation? { reduceMotion ? nil : .snappy }
    private var chipSpring: Animation? { reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.82) }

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
        // Local filter over the loaded saved posts (text and author), no extra requests.
        .searchable(text: $query, prompt: "Search saved posts")
        .toolbar {
            if showsPosts, app.saved.posts.count > 1 {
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
                withAnimation(snappy) {
                    if let old = renaming {
                        folders.rename(old, to: name)
                        if folder == old { folder = String(name.prefix(32)) }
                    } else {
                        folders.create(name)
                        ModulaTips.savedFolderCreated()
                        if case .some(.some(let postID)) = newFolderFor { folders.assign(postID, to: name) }
                    }
                }
                HapticEngine.shared.play(.success)
                newFolderName = ""
            }
            Button("Cancel", role: .cancel) { newFolderName = "" }
        } message: {
            Text("Folders are kept on this iPhone.")
        }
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
        let handleQuery = q.hasPrefix("@") ? String(q.dropFirst()) : q
        return resolved.filter { p in
            (p.text ?? "").localizedCaseInsensitiveContains(q)
                || (p.author?.displayName ?? "").localizedCaseInsensitiveContains(q)
                || (!handleQuery.isEmpty && (p.author?.handle ?? "").localizedCaseInsensitiveContains(handleQuery))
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
                    Text(emptyFilteredMessage)
                        .foregroundStyle(.secondary)
                }
                ForEach(Array(shown.enumerated()), id: \.element.id) { index, post in
                    SavedPostRow(post: post, folder: folders.folder(of: post.id), folders: folders.folders, onMove: { target in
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

    static func emptyMessage(query: String, mediaOnly: Bool, folder: String?) -> String {
        if !query.isEmpty { return "No saved posts match “\(query)”." }
        if mediaOnly {
            return folder.map { "No photos or videos in “\($0)” yet." } ?? "No saved posts with photos or videos yet."
        }
        return "Nothing in “\(folder ?? "")” yet. Long-press a saved post to move it here."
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
    var onMove: (String?) -> Void = { _ in }
    var onNewFolder: () -> Void = {}
    var onUnsave: () -> Void
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        Button {
            app.postActions.ingest(post)
            app.navigation.open(.post(post.id, .root))
            HapticEngine.shared.play(.navigation)
        } label: {
            HStack(alignment: .top, spacing: 12) {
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
        .contextMenu {
            Menu("Move to Folder", systemImage: "folder") {
                ForEach(folders, id: \.self) { name in
                    Button(name, systemImage: name == folder ? "checkmark" : "folder") { onMove(name) }
                }
                Button("New Folder…", systemImage: "folder.badge.plus", action: onNewFolder)
                if folder != nil {
                    Button("Remove from Folder", systemImage: "folder.badge.minus") { onMove(nil) }
                }
            }
            // Round 51: share or copy the post's link from Saved.
            ShareLink(item: ModulaShareLink.post(post.id)) {
                Label("Share", systemImage: "square.and.arrow.up")
            }
            Button("Copy Link", systemImage: "link") {
                UIPasteboard.general.string = ModulaShareLink.post(post.id).absoluteString
                HapticEngine.shared.play(.success)
                app.navigation.flash("Link copied", symbol: "link")
            }
            Button("Unsave", systemImage: "bookmark.slash", role: .destructive, action: onUnsave)
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button("Unsave", role: .destructive, action: onUnsave)
        }
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the saved post")
    }

    private var excerpt: String {
        if let text = post.text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty { return text }
        if !post.media.isEmpty { return "Photo or video" }
        return "Saved post"
    }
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

    func rename(_ old: String, to new: String) {
        let n = String(new.trimmingCharacters(in: .whitespacesAndNewlines).prefix(32))
        guard !n.isEmpty, let i = folders.firstIndex(of: old) else { return }
        if folders.contains(n), n != old { return }
        folders[i] = n
        for (k, v) in assignments where v == old { assignments[k] = n }
        save()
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
