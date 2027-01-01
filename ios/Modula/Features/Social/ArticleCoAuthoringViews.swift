import SwiftUI

// A-N6 views: the byline, the owner's co-author management sheet, the
// people picker, and the invitee's "Shared with you" surface. The
// models, decoding and routes live in ArticleCoAuthoring.swift.

// MARK: - Byline

/// Every accepted author of an article, in byline order (owner first):
/// overlapping avatars plus the names in words. Used by the feed card
/// and the reader header; renders nothing when the article has no
/// accepted co-authors, so single-author articles look exactly as
/// they did before co-authoring.
struct ArticleBylineView: View {
    let owner: SocialAuthor?
    let coAuthors: [SocialAuthor]
    var avatarSize: CGFloat = 22

    private var everyone: [SocialAuthor] {
        var seen = Set<String>()
        return ([owner].compactMap { $0 } + coAuthors).filter { seen.insert($0.id).inserted }
    }

    var namesLabel: String {
        let names = everyone.map(\.displayName)
        switch names.count {
        case 0: return ""
        case 1: return names[0]
        case 2: return "\(names[0]) and \(names[1])"
        default: return names.dropLast().joined(separator: ", ") + " and \(names[names.count - 1])"
        }
    }

    var body: some View {
        if everyone.count > 1 {
            HStack(spacing: 8) {
                HStack(spacing: -8) {
                    ForEach(Array(everyone.prefix(4).enumerated()), id: \.element.id) { _, person in
                        ModulaAvatar(initials: person.initials, url: person.avatarURL, size: avatarSize)
                            .overlay(Circle().stroke(Color(.systemBackground), lineWidth: 1.5))
                    }
                }
                Text(namesLabel)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                if everyone.count > 4 {
                    Text("+\(everyone.count - 4) more")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Written by \(namesLabel)")
            .accessibilityIdentifier("article.byline")
        }
    }
}

// MARK: - Co-authors sheet (owner manages; co-authors view)

/// The co-author list for one article. The owner invites and removes;
/// an accepted co-author sees the same list read-only — the server
/// refuses management from anyone else, and this sheet never offers
/// it. The cap line appears only when the server stated a cap.
struct ArticleCoAuthorsSheet: View {
    let post: SocialPost
    let isOwner: Bool

    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var payload: ArticleCoAuthorsPayload?
    @State private var loadError: String?
    @State private var actionError: String?
    @State private var busyID: String?
    @State private var showsPicker = false

    private var repository: ArticleCoAuthorRepository { ArticleCoAuthorRepository(client: app.client) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ModulaSheetHeader(
                "Co-authors",
                subtitle: isOwner
                    ? "Co-authors can edit this article. Only you can publish it, change who can see it, or delete it."
                    : "People who can edit this article. Only the owner can publish it, change who can see it, or delete it."
            )
            if let actionError {
                Text(actionError)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .padding(.horizontal, ModulaSpacing.lg)
                    .padding(.bottom, ModulaSpacing.sm)
                    .accessibilityIdentifier("article.coauthors.error")
            }
            content
        }
        .task { if payload == nil { await load() } }
        .sheet(isPresented: $showsPicker) {
            Group {
                ModulaSheet(sizing: .form) {
                    ArticlePeoplePickerSheet(
                        excludedIDs: Set((payload?.coAuthors.map(\.profile.id) ?? []) + [post.author?.id].compactMap { $0 }),
                        excludedHandles: Set((payload?.coAuthors.map(\.profile.handle) ?? []) + [post.author?.handle].compactMap { $0 })
                    ) { person in
                        showsPicker = false
                        Task { await invite(person) }
                    }
                }
            }
            .modulaSheetStyle()
        }
        .accessibilityIdentifier("article.coauthors")
    }

    @ViewBuilder
    private var content: some View {
        if let payload {
            ScrollView {
                VStack(alignment: .leading, spacing: ModulaSpacing.md) {
                    if let owner = post.author {
                        coAuthorRow(profile: owner, statusLabel: "Owner", removable: false, busy: false) {}
                    }
                    ForEach(payload.coAuthors) { entry in
                        coAuthorRow(
                            profile: entry.profile,
                            statusLabel: entry.status.label,
                            removable: isOwner,
                            busy: busyID == entry.id
                        ) {
                            Task { await remove(entry) }
                        }
                    }
                    if payload.coAuthors.isEmpty {
                        Text("No co-authors yet.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    if isOwner {
                        if let max = payload.maxCoAuthors {
                            Text("\(payload.activeCount) of \(max) co-author places taken (invited or accepted).")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Button {
                            showsPicker = true
                        } label: {
                            Label("Invite a co-author", systemImage: "person.badge.plus")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity)
                                .frame(minHeight: 44)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(app.appearance.liveAccent)
                        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: ModulaRadius.control, style: .continuous))
                        .disabled(payload.capReached)
                        .accessibilityIdentifier("article.coauthors.invite")
                        if payload.capReached, let max = payload.maxCoAuthors {
                            Text("This article has the maximum of \(max) co-authors the server allows.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(.horizontal, ModulaSpacing.lg)
                .padding(.vertical, ModulaSpacing.md)
            }
        } else if let loadError {
            VStack(spacing: ModulaSpacing.sm) {
                Text(loadError)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Try again") { Task { await load() } }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(app.appearance.liveAccent)
            }
            .frame(maxWidth: .infinity)
            .padding(ModulaSpacing.lg)
        } else {
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(ModulaSpacing.lg)
        }
    }

    private func coAuthorRow(
        profile: SocialAuthor, statusLabel: String, removable: Bool, busy: Bool,
        onRemove: @escaping () -> Void
    ) -> some View {
        HStack(spacing: ModulaSpacing.sm) {
            ModulaAvatar(initials: profile.initials, url: profile.avatarURL, size: 40)
            VStack(alignment: .leading, spacing: 2) {
                Text(profile.displayName)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(profile.handle.isEmpty ? statusLabel : "@\(profile.handle) · \(statusLabel)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if removable {
                if busy {
                    ProgressView()
                } else {
                    Button(role: .destructive, action: onRemove) {
                        Image(systemName: "trash")
                            .font(.subheadline.weight(.semibold))
                            .frame(width: 36, height: 36)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.red)
                    .accessibilityLabel("Remove \(profile.displayName)")
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func load() async {
        loadError = nil
        do {
            payload = try await repository.coAuthors(postID: post.id)
        } catch {
            loadError = (error as? APIError)?.userFacingMessage ?? "Couldn't load co-authors. Try again."
        }
    }

    private func invite(_ person: DiscoverPerson) async {
        actionError = nil
        do {
            try await repository.invite(postID: post.id, profileID: person.id)
            await load()
        } catch {
            actionError = (error as? APIError)?.userFacingMessage ?? "Couldn't send that invitation. Try again."
        }
    }

    private func remove(_ entry: ArticleCoAuthor) async {
        actionError = nil
        busyID = entry.id
        defer { busyID = nil }
        do {
            try await repository.remove(postID: post.id, coAuthorID: entry.id)
            await load()
        } catch {
            actionError = (error as? APIError)?.userFacingMessage ?? "Couldn't remove that co-author. Try again."
        }
    }
}

// MARK: - People picker

/// People search for inviting a co-author — the app's existing search
/// route (GET /v1/search?entityType=profile, the same one composer
/// mentions use), debounced, with results decoded by the Discover
/// decoder. People already on the article (and the owner) are not
/// offered.
struct ArticlePeoplePickerSheet: View {
    let excludedIDs: Set<String>
    let excludedHandles: Set<String>
    var onPick: (DiscoverPerson) -> Void

    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [DiscoverPerson] = []
    @State private var searchTask: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ModulaSheetHeader("Invite a co-author", subtitle: "Search by name or @handle.")
            TextField("Search people", text: $query)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(ModulaSpacing.sm)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: ModulaRadius.control, style: .continuous))
                .padding(.horizontal, ModulaSpacing.lg)
                .padding(.bottom, ModulaSpacing.sm)
                .accessibilityIdentifier("article.coauthors.search")
                .onChange(of: query) { _, value in scheduleSearch(value) }
            ScrollView {
                VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                    if query.trimmingCharacters(in: .whitespaces).isEmpty {
                        Text("Type a name or handle to find someone.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else if results.isEmpty {
                        Text("No one found for “\(query)”.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(results) { person in
                        Button {
                            onPick(person)
                        } label: {
                            HStack(spacing: ModulaSpacing.sm) {
                                ModulaAvatar(initials: person.initials, url: person.avatarURL, size: 40)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(person.displayName)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Text("@\(person.handle)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 0)
                                Text("Invite")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(app.appearance.liveAccent)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Invite \(person.displayName)")
                    }
                }
                .padding(.horizontal, ModulaSpacing.lg)
                .padding(.vertical, ModulaSpacing.sm)
            }
        }
        .accessibilityIdentifier("article.coauthors.picker")
    }

    private func scheduleSearch(_ raw: String) {
        searchTask?.cancel()
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { results = []; return }
        let client = app.client
        searchTask = Task {
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            let escaped = trimmed.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? trimmed
            guard let value = try? await client.json("GET", path: "/v1/search?q=\(escaped)&entityType=profile&limit=10") else { return }
            let people = DiscoverPayloadDecoder.searchPage(from: value).results.compactMap(\.person)
            guard !Task.isCancelled else { return }
            results = people.filter { !excludedIDs.contains($0.id) && !excludedHandles.contains($0.handle) }
        }
    }
}

// MARK: - Shared with you (invitee surface)

/// Invitations and shared articles for the signed-in person, from
/// GET /v1/me/article-collaborations. This is where a co-author
/// invitation is found and answered: the Activity timeline has no
/// co-author invitation kind (see ArticleCoAuthoring.swift), so the
/// invitation lives here and on the article itself (the reader shows
/// the same Accept / Decline to an invitee) — never in a notification
/// this build cannot back with a server type.
struct ArticleSharedWithYouSheet: View {
    let capabilities: PostBackendCapabilities

    @Environment(AppEnvironment.self) private var app
    @State private var items: [ArticleCollaboration]?
    @State private var loadError: String?
    @State private var actionError: String?
    @State private var busyPostID: String?
    @State private var editorContext: ArticleEditorContext?

    private var repository: ArticleCoAuthorRepository { ArticleCoAuthorRepository(client: app.client) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ModulaSheetHeader("Shared with you", subtitle: "Articles other people have invited you to co-author, and the ones you already write together.")
            if let actionError {
                Text(actionError)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .padding(.horizontal, ModulaSpacing.lg)
                    .padding(.bottom, ModulaSpacing.sm)
            }
            content
        }
        .task { if items == nil { await load() } }
        .sheet(item: $editorContext) { context in
            Group {
                if let version = context.article.version ?? context.version {
                    let conversion = ArticleEditDraftBuilder.convert(
                        article: context.article,
                        audience: context.post.audience ?? ModulaPreferences.creatorDefaultAudience.greenfieldValue
                    )
                    ArticleEditorView(
                        client: app.client,
                        capabilities: capabilities,
                        draft: conversion.draft,
                        editing: ArticleEditorStore.EditingContext(
                            postID: context.post.id, version: version,
                            preservedBlocks: conversion.preservedBlocks,
                            originalHeaderAttachmentID: context.article.headerImageAttachmentId,
                            originalHadHeader: context.article.headerImage != nil,
                            onUpdated: { _ in }
                        ),
                        isOwner: context.isOwner
                    )
                } else {
                    ContentUnavailableView(
                        "Article still loading",
                        systemImage: "doc.text",
                        description: Text("The full article has not loaded yet, so there is no version to edit against.")
                    )
                }
            }
        }
        .accessibilityIdentifier("article.shared")
    }

    @ViewBuilder
    private var content: some View {
        if let items {
            if items.isEmpty {
                Text("Nothing has been shared with you yet. When someone invites you to co-author an article, it will appear here.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, ModulaSpacing.lg)
                    .padding(.vertical, ModulaSpacing.md)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: ModulaSpacing.md) {
                        ForEach(items) { item in
                            row(item)
                        }
                    }
                    .padding(.horizontal, ModulaSpacing.lg)
                    .padding(.vertical, ModulaSpacing.md)
                }
            }
        } else if let loadError {
            VStack(spacing: ModulaSpacing.sm) {
                Text(loadError)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                Button("Try again") { Task { await load() } }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(app.appearance.liveAccent)
            }
            .frame(maxWidth: .infinity)
            .padding(ModulaSpacing.lg)
        } else {
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(ModulaSpacing.lg)
        }
    }

    private func row(_ item: ArticleCollaboration) -> some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
            Text(item.post.article.map { ModulaRichText.plainText($0.title) } ?? item.post.text ?? "Article")
                .font(.headline)
                .lineLimit(2)
            if let owner = item.post.author {
                Text("by \(owner.displayName)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: ModulaSpacing.sm) {
                switch item.status {
                case .invited:
                    Text("You've been invited to co-author this article.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    if busyPostID == item.post.id {
                        ProgressView()
                    } else {
                        Button("Decline") { Task { await respond(item, accept: false) } }
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.red)
                        Button("Accept") { Task { await respond(item, accept: true) } }
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(app.appearance.liveAccent)
                            .accessibilityIdentifier("article.shared.accept.\(item.post.id)")
                    }
                case .accepted:
                    Text("You're a co-author.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    if busyPostID == item.post.id {
                        ProgressView()
                    } else {
                        Button("Edit article") { Task { await openEditor(item) } }
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(app.appearance.liveAccent)
                            .accessibilityIdentifier("article.shared.edit.\(item.post.id)")
                    }
                case .declined:
                    Text("You declined this invitation.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                case .unknown:
                    Text("Shared with you.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(ModulaSpacing.sm)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous))
        .accessibilityElement(children: .contain)
    }

    private func load() async {
        loadError = nil
        do {
            items = try await repository.sharedWithMe()
        } catch {
            loadError = (error as? APIError)?.userFacingMessage ?? "Couldn't load articles shared with you. Try again."
        }
    }

    /// Answers an invitation. The row id comes from the payload when
    /// it carried one; otherwise the article's co-author list is
    /// fetched and the viewer's own row is matched — the id is never
    /// guessed.
    private func respond(_ item: ArticleCollaboration, accept: Bool) async {
        actionError = nil
        busyPostID = item.post.id
        defer { busyPostID = nil }
        do {
            let rowID: String
            if let coAuthorID = item.coAuthorID {
                rowID = coAuthorID
            } else {
                let payload = try await repository.coAuthors(postID: item.post.id)
                guard let own = payload.coAuthors.first(where: { app.isViewer($0.profile) }) else {
                    throw APIError.invalidResponse
                }
                rowID = own.id
            }
            try await repository.respond(postID: item.post.id, coAuthorID: rowID, accept: accept)
            await load()
        } catch {
            actionError = (error as? APIError)?.userFacingMessage ?? "Couldn't answer that invitation. Try again."
        }
    }

    private func openEditor(_ item: ArticleCollaboration) async {
        actionError = nil
        busyPostID = item.post.id
        defer { busyPostID = nil }
        do {
            let full = try await repository.fullArticle(postID: item.post.id)
            editorContext = ArticleEditorContext(post: item.post, article: full.article, version: full.version, isOwner: false)
        } catch {
            actionError = (error as? APIError)?.userFacingMessage ?? "Couldn't open that article for editing. Try again."
        }
    }
}
