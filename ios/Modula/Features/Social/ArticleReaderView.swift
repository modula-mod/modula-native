import SwiftUI
import UIKit

// MARK: - Immersive article reader (P12)
//
// Reuses the PDF immersive reader's patterns (PDFImmersiveReader.swift):
// dark canvas, Liquid Glass chrome that hides on a single tap, a contents
// sheet built from the document's own outline (here: the article's headings),
// in-document search, reading progress, last-read position restored locally,
// share / copy actions. The content is a SwiftUI ScrollView of article blocks
// instead of a PDFView — same chrome language, different canvas.

@MainActor
@Observable
final class ArticleReaderModel {
    let post: SocialPost
    private(set) var article: SocialArticle
    private let store: ArticleReadingStore

    var chromeVisible = true
    var topBlock: Int?
    var searchQuery = ""
    var searchResults: [ArticleSearchMatch] = []
    var highlightedBlock: Int?
    var showsOutline = false
    var showsSearch = false
    var showsTextSize = false
    var copiedTick = 0

    struct ArticleSearchMatch: Identifiable, Hashable {
        var id: Int { blockIndex }
        let blockIndex: Int
        let snippet: String
    }

    init(post: SocialPost, article: SocialArticle, store: ArticleReadingStore = .shared) {
        self.post = post
        self.article = article
        self.store = store
        let saved = store.lastBlock(for: post.id)
        topBlock = saved > 0 ? min(saved, max(article.blocks.count - 1, 0)) : nil
    }

    /// Swaps in the full article once GET /v1/posts/:postId/article lands
    /// (feed payloads carry only the summary). Keeps the saved position
    /// clamped to the real block count.
    func replaceArticle(_ full: SocialArticle) {
        article = full
        if let top = topBlock {
            topBlock = min(top, max(full.blocks.count - 1, 0))
        }
        runSearch()
    }

    var hasSavedPosition: Bool { store.lastBlock(for: post.id) > 0 }

    var progressFraction: Double {
        guard article.blocks.count > 1 else { return 1 }
        let top = Double(topBlock ?? 0)
        return min(max(top / Double(article.blocks.count - 1), 0), 1)
    }

    var progressText: String {
        if article.blocks.count <= 1 { return article.readingLabel }
        return "\(Int((progressFraction * 100).rounded()))% read · \(article.readingLabel)"
    }

    func toggleChrome() { chromeVisible.toggle() }

    func savePosition() {
        store.setLastBlock(topBlock ?? 0, for: post.id)
    }

    func jump(to blockIndex: Int) {
        highlightedBlock = blockIndex
        topBlock = blockIndex
        showsOutline = false
        showsSearch = false
    }

    func runSearch() {
        let query = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard query.count >= 2 else { searchResults = []; highlightedBlock = nil; return }
        var matches: [ArticleSearchMatch] = []
        for (index, block) in article.blocks.enumerated() {
            let text = block.plainText
            guard let range = text.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) else { continue }
            let start = text.index(range.lowerBound, offsetBy: -40, limitedBy: text.startIndex) ?? text.startIndex
            let end = text.index(range.upperBound, offsetBy: 80, limitedBy: text.endIndex) ?? text.endIndex
            var snippet = String(text[start..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
            if start != text.startIndex { snippet = "…" + snippet }
            if end != text.endIndex { snippet += "…" }
            matches.append(ArticleSearchMatch(blockIndex: index, snippet: snippet))
            if matches.count >= 50 { break }
        }
        searchResults = matches
    }

    func clearSearch() {
        searchQuery = ""
        searchResults = []
        highlightedBlock = nil
    }
}

/// Find 226: what the reader header may claim, derived only from the post
/// DTO the feed already carried — the same fields PostHeader and the post
/// card render, so a calm surface is never a laundered one. Nothing here
/// is fetched, guessed, or defaulted on: no author means no byline, an
/// unshown note stays unshown, a page is a page only from its DTO block.
struct ArticleReaderTrustContext: Equatable {
    let displayName: String?
    let handle: String?
    let showsVerificationBadge: Bool
    let affiliationCount: Int
    let isPage: Bool
    let isEdited: Bool
    let showsCommunityNote: Bool

    init(post: SocialPost) {
        displayName = post.author?.displayName
        handle = post.author.flatMap { $0.handle.isEmpty ? nil : $0.handle }
        showsVerificationBadge = post.author.map {
            $0.effectiveBadge.isVerified || $0.effectiveBadge.isTrustedVerifier
        } ?? false
        affiliationCount = post.author?.affiliations.count ?? 0
        isPage = post.author?.page != nil
        isEdited = post.isEdited
        showsCommunityNote = post.communityNote?.isShown ?? false
    }
}

/// Find 226: the in-reader text-size choice, remembered on device and
/// applied as a multiplier on top of Dynamic Type. A stored value that is
/// not one of the offered choices (older build, hand-edited defaults)
/// falls back to 1 rather than rendering at an arbitrary size.
enum ArticleReaderTextScale {
    static let storageKey = "modula.article.reader.textScale"
    static let choices: [CGFloat] = [0.9, 1.0, 1.15, 1.3]

    static func validated(_ stored: Double) -> CGFloat {
        choices.first { abs(Double($0) - stored) < 0.001 } ?? 1.0
    }
}

/// A-N3: what the reader may offer beyond reading, decided from the post
/// DTO and the surface the reader was opened from — never guessed.
/// The editor preview renders this same reader with a stub post
/// (ArticleEditorStore.previewPost: author nil, counts empty, local
/// images attached), so nothing here may treat a preview as a live post.
enum ArticleReaderActions {
    /// Reactions and comments are post-generic machinery keyed by post
    /// id — the feed card and the post detail run them for article posts
    /// through PostActionController and PostCommentsView with no kind
    /// check anywhere — so the reader footer can run them too, but only
    /// for a real published post, never for the editor's preview stub.
    static func engagementOffered(post: SocialPost, hasLocalPreviewImages: Bool) -> Bool {
        post.author != nil && !hasLocalPreviewImages
    }

    /// Follow-the-author is offered only to a signed-in reader looking at
    /// someone else's article. Ownership is the app's one resolution
    /// (AppEnvironment.postOwnership), so an article by the reader, an
    /// identity they act as, or a page they hold a role on never offers
    /// it — and neither does an author with no handle to follow.
    static func followOffered(post: SocialPost, ownership: PostOwnership, signedIn: Bool) -> Bool {
        guard signedIn, !ownership.isOwn, let author = post.author else { return false }
        return !author.handle.isEmpty
    }
}

struct ArticleReaderView: View {
    let post: SocialPost
    /// Starts as the feed summary when the post came from a feed; the full
    /// body is fetched on appear (see loadFullArticleIfNeeded).
    @State private var article: SocialArticle
    /// Editor preview: block media id → local image (not yet uploaded).
    var localImages: [String: UIImage] = [:]

    @State private var model: ArticleReaderModel
    @Environment(\.dismiss) private var dismiss
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showsShare = false
    /// A-N6: the article's co-author list as the server states it
    /// (fetched on open; the DTO's accepted byline is the fallback
    /// until it lands), plus the sheets and state the collaboration
    /// bar drives.
    @State private var coAuthorPayload: ArticleCoAuthorsPayload?
    @State private var showsCoAuthors = false
    @State private var respondBusy = false
    @State private var respondError: String?
    @State private var showsArticleEditor = false
    @State private var showsComments = false
    @State private var followBusy = false
    /// Device preference only — no account data, so it rightly survives an
    /// account switch (unlike reading positions, which are purged).
    @AppStorage(ArticleReaderTextScale.storageKey) private var storedTextScale: Double = 1.0
    // Find 226: Dynamic Type bases; the remembered in-reader scale
    // multiplies on top instead of replacing the system size.
    @ScaledMetric(relativeTo: .title) private var titleSize: CGFloat = 28
    @ScaledMetric(relativeTo: .title2) private var heading1Size: CGFloat = 24
    @ScaledMetric(relativeTo: .title3) private var heading2Size: CGFloat = 20
    @ScaledMetric(relativeTo: .headline) private var heading3Size: CGFloat = 17
    @ScaledMetric(relativeTo: .body) private var bodySize: CGFloat = 17
    @ScaledMetric(relativeTo: .subheadline) private var codeSize: CGFloat = 14

    private var textScale: CGFloat { ArticleReaderTextScale.validated(storedTextScale) }
    private var trust: ArticleReaderTrustContext { ArticleReaderTrustContext(post: post) }

    /// A-N6: every co-author row the reader knows about — the fetched
    /// list wins; before it lands (or if it fails) the article DTO's
    /// own accepted rows are what the byline and role use.
    private var allCoAuthors: [ArticleCoAuthor] { coAuthorPayload?.coAuthors ?? article.coAuthors }
    private var acceptedCoAuthors: [ArticleCoAuthor] { allCoAuthors.filter(\.isAccepted) }
    private var viewerRole: ArticleViewerRole { app.articleViewerRole(for: post, coAuthors: allCoAuthors) }
    private var coAuthorRepository: ArticleCoAuthorRepository { ArticleCoAuthorRepository(client: app.client) }
    /// Edit entry point (A-N1): the author alone — the same primary
    /// ownership the post edit path requires — and only once the full
    /// article (with its version) has loaded, because the PATCH needs
    /// that version as expectedVersion.
    private var canEditArticle: Bool {
        post.kind == .article
            && app.postActions.capabilities.articleEdit
            && app.postOwnership(for: post).canEditOrDelete
    }

    init(post: SocialPost, article: SocialArticle, localImages: [String: UIImage] = [:]) {
        self.post = post
        _article = State(initialValue: article)
        self.localImages = localImages
        _model = State(initialValue: ArticleReaderModel(post: post, article: article))
    }

    /// Feed/profile payloads carry only the article summary (no body). The
    /// full body lives behind GET /v1/posts/:postId/article — fetch it once
    /// when the reader opens on a summary-only article. Editor previews
    /// (localImages set) and long posts never fetch.
    private func loadFullArticleIfNeeded() async {
        guard article.isSummaryOnly, post.kind == .article, localImages.isEmpty else { return }
        do {
            let value = try await app.client.authenticatedJSON("GET", path: "/v1/posts/\(post.id)/article")
            if let full = SocialArticle(json: value["article"] ?? value), !full.isSummaryOnly {
                article = full
                model.replaceArticle(full)
            }
        } catch {
            // Keep the summary: the header + excerpt still render, and the
            // reader chrome stays usable. A later open retries.
        }
    }

    private var motion: Animation? { reduceMotion ? nil : .smooth(duration: 0.28) }

    var body: some View {
        ZStack(alignment: .top) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    header
                    ForEach(Array(article.blocks.enumerated()), id: \.offset) { index, block in
                        blockView(block, index: index)
                            .id(index)
                    }
                    footer
                }
                // Find 226: a readable line length on wide screens,
                // centred; phones are narrower than the cap already.
                .frame(maxWidth: 680)
                .frame(maxWidth: .infinity)
            }
            .scrollPosition(id: $model.topBlock)
            .scrollIndicators(.hidden)
            .onTapGesture { model.toggleChrome() }
            if model.chromeVisible {
                chrome
                    .transition(.opacity)
            }
        }
        .background(Color(.systemBackground))
        .task { await loadFullArticleIfNeeded() }
        .task { await loadCoAuthors() }
        .sheet(isPresented: $showsCoAuthors) {
            Group {
                ModulaSheet(sizing: .form) {
                    ArticleCoAuthorsSheet(post: post, isOwner: viewerRole == .owner)
                }
            }
            .modulaSheetStyle()
        }
        .onDisappear { model.savePosition() }
        .animation(motion, value: model.chromeVisible)
        .modulaSensoryFeedback(.success, trigger: model.copiedTick)
        .accessibilityIdentifier("article.reader")
        .sheet(isPresented: $model.showsOutline) {
            Group {
                ModulaSheet(sizing: .form) {
                    ArticleOutlineSheet(article: article, topBlock: model.topBlock ?? 0) { index in
                        model.jump(to: index)
                    }
                }
            }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $showsArticleEditor) {
            Group {
                if let version = article.version {
                    let conversion = ArticleEditDraftBuilder.convert(
                        article: article,
                        audience: post.audience ?? ModulaPreferences.creatorDefaultAudience.greenfieldValue
                    )
                    ArticleEditorView(
                        client: app.client,
                        capabilities: app.postActions.capabilities,
                        draft: conversion.draft,
                        editing: ArticleEditorStore.EditingContext(
                            postID: post.id, version: version,
                            preservedBlocks: conversion.preservedBlocks,
                            originalHeaderAttachmentID: article.headerImageAttachmentId,
                            originalHadHeader: article.headerImage != nil,
                            onUpdated: { updated in
                                article = updated
                                model.replaceArticle(updated)
                            }
                        ),
                        isOwner: viewerRole == .owner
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
        .sheet(isPresented: $showsShare) {
            Group {
                ModulaSheet(sizing: .content()) {
                    ArticleShareSheet(post: post, article: article) { copied in
                        if copied { model.copiedTick &+= 1 }
                        showsShare = false
                    }
                }
            }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $showsComments) {
            Group {
                PostCommentsSheet(postID: post.id, commentCount: livePost.replyCount, postAuthorID: post.author?.id)
            }
            .modulaSheetStyle()
        }
        // Follow state comes from the author's own profile session — the
        // same store the profile surface reads and writes — loaded here
        // only when the control could actually be offered.
        .task(id: post.author?.handle) {
            guard showsFollowAuthor, let author = post.author else { return }
            await app.profile.loadIfNeeded(
                .handle(author.handle),
                handleHint: author.handle,
                accountHandle: app.auth.account?.primaryHandle,
                catalogue: app.catalogue.products)
        }
    }

    /// The store's current copy of this post, so the footer's counts and
    /// reaction state follow an action taken here (or anywhere else).
    private var livePost: SocialPost { app.posts.resolved(post) }

    private var engagementOffered: Bool {
        ArticleReaderActions.engagementOffered(post: post, hasLocalPreviewImages: !localImages.isEmpty)
    }

    private var showsFollowAuthor: Bool {
        ArticleReaderActions.followOffered(
            post: post, ownership: app.postOwnership(for: post), signedIn: app.auth.isSignedIn)
    }

    /// The author's loaded profile, once the session lands; the follow
    /// control renders only from this, so it never shows a guessed state.
    private var authorProfile: ModulaProfile? {
        guard let author = post.author, !author.handle.isEmpty else { return nil }
        return app.profile.session(for: .handle(author.handle), handleHint: author.handle).profile
    }

    /// @handle · time · Edited, each part only when the DTO carries it.
    private var bylineContext: String {
        var parts: [String] = []
        if let handle = trust.handle { parts.append("@\(handle)") }
        parts.append(ActivityRelativeTime.string(from: post.createdAt))
        if trust.isEdited { parts.append("Edited") }
        return parts.joined(separator: " · ")
    }

    // MARK: Co-authoring (A-N6)

    /// The viewer's own business with this article, and nothing else:
    /// an invitee gets the invitation with Accept / Decline (there is
    /// no notification type for this — see ArticleCoAuthoring.swift);
    /// the owner and accepted co-authors get the co-author list and
    /// the editor. Publish, audience and delete controls do not exist
    /// in the reader for anyone; in the editor they are owner-only.
    @ViewBuilder
    private var collaborationBar: some View {
        if viewerRole == .invited {
            VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                Text("\(post.author?.displayName ?? "The author") invited you to co-author this article.")
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                if let respondError {
                    Text(respondError)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
                HStack(spacing: ModulaSpacing.sm) {
                    Button("Decline") { Task { await respondToInvitation(accept: false) } }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.red)
                        .disabled(respondBusy)
                    Button("Accept") { Task { await respondToInvitation(accept: true) } }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(app.appearance.liveAccent)
                        .disabled(respondBusy)
                        .accessibilityIdentifier("article.reader.invitation.accept")
                    if respondBusy { ProgressView() }
                }
            }
            .padding(ModulaSpacing.sm)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous))
            .accessibilityIdentifier("article.reader.invitation")
        } else if viewerRole.canEditArticle {
            HStack(spacing: ModulaSpacing.sm) {
                Button {
                    showsCoAuthors = true
                } label: {
                    Label("Co-authors", systemImage: "person.2")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(app.appearance.liveAccent)
                .accessibilityIdentifier("article.reader.coauthors")
                Button {
                    Task { await openRemoteEditor() }
                } label: {
                    Label("Edit article", systemImage: "pencil")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(app.appearance.liveAccent)
                .accessibilityIdentifier("article.reader.edit")
            }
        }
    }

    private func loadCoAuthors() async {
        guard app.auth.isSignedIn, post.kind == .article else { return }
        if let payload = try? await coAuthorRepository.coAuthors(postID: post.id) {
            coAuthorPayload = payload
        }
    }

    private func respondToInvitation(accept: Bool) async {
        respondError = nil
        respondBusy = true
        defer { respondBusy = false }
        do {
            guard let own = allCoAuthors.first(where: { app.isViewer($0.profile) }) else {
                throw APIError.invalidResponse
            }
            try await coAuthorRepository.respond(postID: post.id, coAuthorID: own.id, accept: accept)
            await loadCoAuthors()
        } catch {
            respondError = (error as? APIError)?.userFacingMessage ?? "Couldn't answer that invitation. Try again."
        }
    }

    private func openRemoteEditor() async {
        do {
            let full = try await coAuthorRepository.fullArticle(postID: post.id)
            article = full.article
            model.replaceArticle(full.article)
            showsArticleEditor = true
        } catch {
            respondError = (error as? APIError)?.userFacingMessage ?? "Couldn't open the editor. Try again."
        }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            if let headerImage = article.headerImage, let url = headerImage.url {
                ModulaRemoteImage(url: url, cacheKey: "article:\(post.id):header", maximumPixelSize: 1_600) { phase in
                    switch phase {
                    case .success(let image):
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(maxWidth: .infinity)
                            .frame(height: 220)
                            .clipped()
                            .clipShape(RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous))
                    case .loading:
                        RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous)
                            .fill(Color.primary.opacity(0.06))
                            .frame(height: 220)
                    case .failure:
                        EmptyView()
                    }
                }
                .accessibilityLabel(headerImage.altText ?? "Article header image")
            } else if let local = localImages["header"] {
                Image(uiImage: local)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: .infinity)
                    .frame(height: 220)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous))
            }
            Text("Article")
                .font(.caption.weight(.bold))
                .foregroundStyle(app.appearance.liveAccent)
                .textCase(.uppercase)
                .accessibilityIdentifier("article.reader.badge")
            Text(ModulaRichText.plainText(article.title))
                .font(.system(size: titleSize * textScale, weight: .bold, design: app.appearance.fontDesign))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("article.reader.title")
            if let subtitle = article.subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.system(size: bodySize * textScale, design: app.appearance.fontDesign))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if article.isSummaryOnly, !article.excerpt.isEmpty {
                // Summary-only (full body still loading or unavailable):
                // show the server excerpt rather than an empty page.
                Text(article.excerpt)
                    .font(.system(size: bodySize * textScale, design: app.appearance.fontDesign))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("article.reader.excerpt")
            }
            // Find 226: byline parity with PostHeader — avatar, name,
            // verification badge, affiliation, Page marker, @handle,
            // Edited — every element only from the post DTO (see
            // ArticleReaderTrustContext).
            if let author = post.author {
                HStack(spacing: 10) {
                    ModulaAvatar(initials: author.initials, url: author.avatarURL, size: 40)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 4) {
                            Text(author.displayName)
                                .font(.subheadline.weight(.semibold))
                                .lineLimit(2)
                            if trust.showsVerificationBadge {
                                VerificationBadgeView(badge: author.effectiveBadge, size: 14)
                                    .accessibilityLabel(author.effectiveBadge.accessibilityLabel)
                            }
                            if trust.isPage {
                                Text("Page")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Color.primary.opacity(0.06), in: Capsule())
                                    .accessibilityLabel("Page")
                            }
                            // Last in the line (#675): its 44 pt hit
                            // width pushes no chip. Not nested in any
                            // control here.
                            AffiliationBylineBadge(affiliations: author.affiliations, size: 15)
                        }
                        Text(bylineContext)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("article.reader.byline")
                    }
                    Spacer(minLength: 0)
                    followAuthorButton
                }
            } else {
                Text(bylineContext)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("article.reader.byline")
            }
            if !acceptedCoAuthors.isEmpty {
                ArticleBylineView(owner: post.author, coAuthors: acceptedCoAuthors.map(\.profile), avatarSize: 26)
            }
            collaborationBar
            Text(article.readingLabel)
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("article.reader.readingTime")
            if model.hasSavedPosition {
                Button("Continue reading") { model.jump(to: model.topBlock ?? 0) }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(app.appearance.liveAccent)
                    .accessibilityIdentifier("article.reader.continue")
            }
            if trust.showsCommunityNote, let note = post.communityNote {
                // Find 226: a note the server marks shown appears in the
                // reader too, above the body — never promoted locally.
                CommunityNoteCard(post: post, note: note)
            }
        }
        .padding(.horizontal, ModulaSpacing.lg)
        .padding(.top, 72)
        .padding(.bottom, ModulaSpacing.md)
    }

    // MARK: Blocks

    @ViewBuilder
    private func blockView(_ block: SocialArticleBlock, index: Int) -> some View {
        let highlighted = model.highlightedBlock == index
        Group {
            switch block {
            case .paragraph(let spans):
                Text(spans.attributedString)
                    .font(.system(size: bodySize * textScale, design: app.appearance.fontDesign))
                    .lineSpacing(bodySize * 0.35 * textScale)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, ModulaSpacing.lg)
                    .padding(.vertical, 7)
            case .heading(let level, let spans):
                let size: CGFloat = level == 1 ? heading1Size : level == 2 ? heading2Size : heading3Size
                Text(spans.plainText)
                    .font(.system(size: size * textScale, weight: .bold, design: app.appearance.fontDesign))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, ModulaSpacing.lg)
                    .padding(.top, level == 1 ? 22 : 16)
                    .padding(.bottom, 6)
            case .quote(let spans):
                HStack(spacing: ModulaSpacing.sm) {
                    Capsule().fill(app.appearance.liveAccent).frame(width: 3)
                    Text(spans.attributedString)
                        .font(.system(size: bodySize * textScale, design: app.appearance.fontDesign).italic())
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, ModulaSpacing.lg)
                .padding(.vertical, 10)
            case .divider:
                Divider()
                    .padding(.horizontal, ModulaSpacing.lg)
                    .padding(.vertical, 14)
            case .list(let ordered, let items):
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(Array(items.enumerated()), id: \.offset) { itemIndex, item in
                        HStack(alignment: .top, spacing: 8) {
                            Text(ordered ? "\(itemIndex + 1)." : "•").font(.system(size: bodySize * textScale))
                            Text(item.attributedString)
                                .font(.system(size: bodySize * textScale, design: app.appearance.fontDesign))
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .padding(.horizontal, ModulaSpacing.lg)
                .padding(.vertical, 7)
            case .code(let text, _):
                Text(text)
                    .font(.system(size: codeSize * textScale, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(ModulaSpacing.sm)
                    .background(Color.primary.opacity(0.05))
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .padding(.horizontal, ModulaSpacing.lg)
                    .padding(.vertical, 7)
            case .image(let media, let caption):
                VStack(alignment: .leading, spacing: 6) {
                    if let local = localImages[media.id] {
                        Image(uiImage: local)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: .infinity)
                            .clipShape(RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous))
                    } else if let url = media.url {
                        ModulaRemoteImage(url: url, cacheKey: "article:\(post.id):\(media.id)", maximumPixelSize: 1_600) { phase in
                            switch phase {
                            case .success(let image):
                                Image(uiImage: image)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(maxWidth: .infinity)
                                    .clipShape(RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous))
                            case .loading:
                                RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous)
                                    .fill(Color.primary.opacity(0.06))
                                    .frame(height: 180)
                            case .failure:
                                ContentUnavailableView("Image unavailable", systemImage: "photo")
                                    .frame(height: 120)
                            }
                        }
                    } else {
                        // No resolved URL: an older server without find
                        // 226's imageUrls map, or an attachment the server
                        // could not resolve. Honest placeholder, no gap.
                        ContentUnavailableView("Image unavailable", systemImage: "photo")
                            .frame(height: 120)
                    }
                    if let caption, !caption.isEmpty {
                        Text(caption)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else if let alt = media.altText, !alt.isEmpty {
                        Text(alt)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, ModulaSpacing.lg)
                .padding(.vertical, 10)
                .accessibilityLabel(media.altText ?? caption ?? "Article image")
            }
        }
        .background(highlighted ? app.appearance.liveAccent.opacity(0.14) : Color.clear)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    // MARK: Follow the author

    /// Follow/Following for the article's author, in the byline row. Runs
    /// through ProfileStore exactly as the profile surface does (optimistic
    /// state, server copy wins, failure reverts), and renders only once
    /// the author's real follow state has loaded.
    @ViewBuilder
    private var followAuthorButton: some View {
        if showsFollowAuthor, let author = post.author, let profile = authorProfile {
            Button {
                Task { await toggleAuthorFollow(profile) }
            } label: {
                Group {
                    if followBusy {
                        ProgressView().controlSize(.small)
                    } else if profile.isFollowing {
                        Label("Following", systemImage: "checkmark")
                    } else {
                        Text("Follow")
                    }
                }
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .padding(.horizontal, 14)
                .frame(minHeight: ModulaLayout.minimumTouch)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .foregroundStyle(profile.isFollowing ? Color.primary : Color.white)
            .background(
                profile.isFollowing ? Color.primary.opacity(0.08) : app.appearance.liveAccent,
                in: Capsule())
            .disabled(followBusy)
            .accessibilityLabel(profile.isFollowing
                ? "Following \(author.displayName). Tap to unfollow"
                : "Follow \(author.displayName)")
            .accessibilityIdentifier("article.reader.followAuthor")
        }
    }

    /// The feed card's exact reaction path (SharedFeedPostCard.onLike):
    /// ingest, toggle through PostActionController, then sync the
    /// visible engagement so every surface agrees.
    private func toggleReaction() async {
        let current = app.posts.resolved(post)
        if !current.liked { app.actingActor.celebrateEngagement(.like) }
        app.postActions.ingest(current)
        await app.postActions.toggleLike(current)
        app.home.syncVisibleEngagement()
    }

    private func toggleAuthorFollow(_ profile: ModulaProfile) async {
        guard !followBusy else { return }
        followBusy = true
        defer { followBusy = false }
        let identity = ProfileIdentity.handle(profile.handle)
        if profile.isFollowing {
            await app.profile.unfollow(identity: identity, handleHint: profile.handle)
        } else {
            await app.profile.follow(
                identity: identity, handleHint: profile.handle, signedIn: app.auth.isSignedIn)
            app.actingActor.celebrateEngagement(.follow)
        }
    }

    // MARK: Footer

    private var footer: some View {
        let live = livePost
        return VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            Divider()
            HStack(spacing: ModulaSpacing.md) {
                if engagementOffered {
                    // The same post-generic machinery the feed card runs:
                    // reactions through PostActionController, comments
                    // through PostCommentsSheet, both keyed by post id.
                    Button {
                        Task { await toggleReaction() }
                    } label: {
                        Label("\(live.likeCount) reactions",
                              systemImage: live.liked || live.viewerReaction != nil ? "heart.fill" : "heart")
                    }
                    .accessibilityIdentifier("article.reader.react")
                    Button {
                        showsComments = true
                    } label: {
                        Label("\(live.replyCount) comments", systemImage: "text.bubble")
                    }
                    .accessibilityIdentifier("article.reader.comments")
                } else {
                    Label("\(live.likeCount) reactions", systemImage: "heart")
                    Label("\(live.replyCount) comments", systemImage: "text.bubble")
                }
                Label("\(live.repostCount) reposts", systemImage: "repeat")
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .buttonStyle(.plain)
            Button("Copy article link") {
                PostSharing.ifPublic(post, app: app) { server in
                    UIPasteboard.general.string = server.shareURL.absoluteString
                    model.copiedTick &+= 1
                }
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(app.appearance.liveAccent)
        }
        .padding(.horizontal, ModulaSpacing.lg)
        .padding(.vertical, ModulaSpacing.xl)
    }

    // MARK: Chrome (same language as the PDF reader: glass, hides on tap)

    private var chrome: some View {
        VStack(spacing: 10) {
            topBar
            if model.showsSearch { searchBar }
            Spacer(minLength: 0)
            bottomBar
        }
        .padding(.horizontal, ModulaSpacing.sm)
        .padding(.bottom, ModulaSpacing.xxs)
    }

    private var topBar: some View {
        ModulaGlassGroup(spacing: 10) {
            HStack(spacing: ModulaSpacing.xs) {
                ModulaGlassIconButton(title: "Close reader", systemImage: "chevron.down", size: 40) {
                    model.savePosition()
                    dismiss()
                }
                .accessibilityIdentifier("article.reader.close")
                VStack(alignment: .leading, spacing: 1) {
                    Text(ModulaRichText.plainText(article.title.isEmpty ? "Long post" : article.title))
                        .font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(model.progressText).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                        .accessibilityIdentifier("article.reader.progress")
                }
                .padding(.horizontal, ModulaSpacing.sm).padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .modulaGlass(in: Capsule(), interactive: false)
                ModulaHeaderActionGroup(standalone: true) {
                    Button {
                        withAnimation(motion) { model.showsSearch.toggle() }
                        if !model.showsSearch { model.clearSearch() }
                    } label: { Image(systemName: "magnifyingglass") }
                        .accessibilityLabel("Search in article")
                        .accessibilityIdentifier("article.reader.search")
                    Button { model.showsOutline = true } label: { Image(systemName: "list.bullet.indent") }
                        .accessibilityLabel("Contents")
                        .accessibilityIdentifier("article.reader.contents")
                        .disabled(article.headings.isEmpty)
                    if canEditArticle {
                        Button { showsArticleEditor = true } label: { Image(systemName: "pencil") }
                            .accessibilityLabel("Edit article")
                            .accessibilityIdentifier("article.reader.edit")
                    }
                    Button { showsShare = true } label: { Image(systemName: "square.and.arrow.up") }
                        .accessibilityLabel("Share article")
                        .accessibilityIdentifier("article.reader.share")
                }
            }
        }
    }

    private var searchBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: ModulaSpacing.xs) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search article", text: Binding(
                    get: { model.searchQuery },
                    set: { model.searchQuery = $0; model.runSearch() }
                ))
                .submitLabel(.search)
                .accessibilityIdentifier("article.reader.searchField")
                if !model.searchQuery.isEmpty {
                    Button("Clear") { model.clearSearch() }
                        .font(.caption.weight(.semibold))
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .modulaGlass(in: Capsule(), interactive: false)
            if model.searchQuery.trimmingCharacters(in: .whitespaces).count >= 2 {
                if model.searchResults.isEmpty {
                    Text("No results")
                        .font(.caption).foregroundStyle(.secondary)
                        .padding(.horizontal, 14)
                } else {
                    ForEach(model.searchResults) { match in
                        Button {
                            model.jump(to: match.blockIndex)
                        } label: {
                            Text(match.snippet)
                                .font(.caption)
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(.plain)
                        .padding(.horizontal, 14).padding(.vertical, 4)
                        .accessibilityIdentifier("article.reader.searchResult")
                    }
                }
            }
        }
    }

    private var bottomBar: some View {
        VStack(spacing: 8) {
            if model.showsTextSize {
                HStack(spacing: ModulaSpacing.sm) {
                    Text("Text size").font(.caption.weight(.semibold))
                    ForEach(ArticleReaderTextScale.choices, id: \.self) { scale in
                        Button(scale == 0.9 ? "Small" : scale == 1.0 ? "Default" : scale == 1.15 ? "Large" : "Largest") {
                            storedTextScale = Double(scale)
                        }
                        .font(.caption.weight(textScale == scale ? .bold : .regular))
                        .foregroundStyle(textScale == scale ? app.appearance.liveAccent : .primary)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(textScale == scale ? app.appearance.liveAccent.opacity(0.12) : Color.clear)
                        .clipShape(Capsule())
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 8)
                .modulaGlass(in: Capsule(), interactive: false)
            }
            HStack(spacing: 10) {
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.18)).frame(height: 4)
                        Capsule().fill(app.appearance.liveAccent)
                            .frame(width: max(4, proxy.size.width * CGFloat(model.progressFraction)), height: 4)
                    }
                    .frame(maxHeight: .infinity)
                }
                .frame(height: 30)
                .padding(.horizontal, ModulaSpacing.md)
                .modulaGlass(in: Capsule(), interactive: false)
                .accessibilityElement()
                .accessibilityIdentifier("article.reader.progressBar")
                .accessibilityLabel("Reading progress")
                .accessibilityValue(model.progressText)
                Button {
                    withAnimation(motion) { model.showsTextSize.toggle() }
                } label: {
                    Image(systemName: "textformat.size")
                }
                .accessibilityLabel("Text size")
                .accessibilityIdentifier("article.reader.textSize")
                .padding(10)
                .modulaGlass(in: Circle(), interactive: true)
            }
        }
    }
}

// MARK: - Contents sheet (headings)

private struct ArticleOutlineSheet: View {
    let article: SocialArticle
    let topBlock: Int
    var onJump: (Int) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ModulaSheetHeader("Contents", subtitle: "\(article.headings.count) headings · \(article.readingLabel)")
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(article.headings, id: \.blockIndex) { heading in
                        Button {
                            onJump(heading.blockIndex)
                        } label: {
                            HStack {
                                Text(ModulaRichText.plainText(heading.text))
                                    .font(heading.level == 1 ? .headline : .subheadline)
                                    .foregroundStyle(.primary)
                                    .lineLimit(2)
                                Spacer(minLength: 8)
                                if heading.blockIndex <= topBlock {
                                    Image(systemName: "checkmark")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.leading, CGFloat((heading.level - 1) * 16) + 4)
                            .padding(.vertical, 8)
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("article.reader.outline.\(heading.blockIndex)")
                    }
                }
                .padding(.horizontal, ModulaSpacing.md)
                .padding(.bottom, ModulaSpacing.lg)
            }
        }
    }
}

// MARK: - Share sheet

private struct ArticleShareSheet: View {
    let post: SocialPost
    let article: SocialArticle
    var onDone: (Bool) -> Void
    @Environment(AppEnvironment.self) private var app
    @State private var qrCode: ArticleQRCode?

    /// A server-verified public article link, ready to show as a code.
    struct ArticleQRCode: Identifiable {
        let id = UUID()
        let title: String
        let url: URL
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ModulaShareSheet(payload: .post(
                id: post.id, authorName: post.author?.displayName,
                excerpt: article.title.isEmpty ? post.text : article.title,
                hasMedia: !post.media.isEmpty))
            Button {
                // The same checked gate as Copy Link (PostSharing.access
                // names the QR explicitly): the code encodes only the
                // link from the server copy, and only when that copy is
                // public. Anything else explains itself and encodes
                // nothing.
                PostSharing.ifPublic(post, app: app, otherwise: { access in
                    if let reason = access.reason {
                        app.navigation.flash(reason, symbol: "qrcode")
                    }
                }) { server in
                    let title = ModulaRichText.plainText(article.title)
                    qrCode = ArticleQRCode(
                        title: title.isEmpty ? "Article" : title,
                        url: server.shareURL)
                }
            } label: {
                Label("Show QR code", systemImage: "qrcode")
                    .font(.subheadline.weight(.medium))
                    .frame(minHeight: 44)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 20)
            .accessibilityIdentifier("article.reader.showQR")
            if !article.plainText.isEmpty {
                Button {
                    // Checked at the tap, against the server copy; a
                    // cached public flag never exports the article.
                    PostSharing.ifPublic(post, app: app, otherwise: { _ in }) { _ in
                        UIPasteboard.general.string = article.plainText
                        onDone(true)
                    }
                } label: {
                    Label("Copy article text", systemImage: "doc.on.doc")
                        .font(.subheadline.weight(.medium))
                        .frame(minHeight: 44)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 20)
                .padding(.bottom, 8)
            }
        }
        .sheet(item: $qrCode) { code in
            Group {
                ModulaSheet(sizing: .content()) {
                    ArticleQRCodeView(title: code.title, url: code.url)
                }
            }
            .modulaSheetStyle()
        }
    }
}

// MARK: - QR code (A-N3)

/// The article's public link as a QR code, rendered on-device with the
/// app's shared branded QR (ModulaQRMatrix over CoreImage's
/// CIQRCodeGenerator, the same renderer the identity and call codes
/// use). The title and the link itself sit alongside the code, so what
/// the code opens is never a mystery.
private struct ArticleQRCodeView: View {
    let title: String
    let url: URL
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: ModulaSpacing.md) {
            ModulaSheetHeader("Article QR code", subtitle: "Scan to open this article in modula")
            if let matrix = ModulaQRMatrix.make(url.absoluteString) {
                ModulaBrandedQRCode(matrix: matrix, accent: app.appearance.liveAccent) {
                    Image(systemName: "doc.richtext")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(app.appearance.liveAccent)
                }
                .frame(width: 232, height: 232)
                .padding(20)
                .background(RoundedRectangle(cornerRadius: 28, style: .continuous).fill(.white))
                .accessibilityLabel("QR code for \(title)")
            } else {
                Text("This link could not be turned into a QR code.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Text(title)
                .font(.headline)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Text(url.absoluteString)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .textSelection(.enabled)
            Button("Done") { dismiss() }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(app.appearance.liveAccent)
                .accessibilityIdentifier("article.qr.done")
        }
        .padding(.horizontal, ModulaSpacing.lg)
        .padding(.bottom, ModulaSpacing.lg)
        .accessibilityIdentifier("article.qr")
    }
}
