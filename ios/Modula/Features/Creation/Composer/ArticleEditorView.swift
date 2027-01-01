import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Article / long-post editor (P12)
//
// Two modes in one editor, matching the FEATURES.md build order: a 10,000-char
// "long post" (Threads Snippets model) and a full Article (title, subtitle,
// header image, heading / paragraph / quote / image / divider blocks, **bold**
// and _italic_ markup inside paragraph text). Preview opens the same immersive
// reader the feed uses. Publishing is live on the server (P12, verified in
// production 2026-12-25); opened with an editing context, the same editor
// edits a published article via PATCH /v1/posts/:postId/article.

struct ArticleEditorView: View {
    private let client: GreenfieldClient
    private let capabilities: PostBackendCapabilities

    @State private var store: ArticleEditorStore
    @Environment(\.dismiss) private var dismiss
    @Environment(AppEnvironment.self) private var app
    @Environment(\.colorScheme) private var scheme

    /// Find 333: the writing surface chosen in Settings › Appearance,
    /// honoured here and nowhere it cannot be kept. Fonts are relative
    /// text styles in the surface's design, so Dynamic Type, VoiceOver
    /// and Dictation behave exactly as they did with fixed point sizes —
    /// only now they scale.
    private var writingSurface: AppearanceStore.WritingSurface { app.appearance.writingSurface }
    private var writingDesign: Font.Design { writingSurface.fontDesign(appDesign: app.appearance.fontDesign) }

    @State private var showsPreview = false
    @State private var showsDrafts = false
    /// A-N6: articles shared with the signed-in person (invitations
    /// and co-authored articles), from the editor's footer.
    @State private var showsShared = false
    /// Slice B: Moliboo desk, contents and chapters.
    @State private var showsWritingDesk = false
    @State private var scrollTargetID: String?
    @State private var headerPickerItem: PhotosPickerItem?
    @State private var blockImagePickerItem: PhotosPickerItem?
    @State private var blockImageTargetID: String?
    @State private var draftSavedAt: Date?
    /// A-N6: false when an accepted co-author (not the owner) is the
    /// one editing a published article; drives the role banner. The
    /// server enforces the same owner/co-author split.
    let isOwner: Bool

    init(
        client: GreenfieldClient,
        capabilities: PostBackendCapabilities,
        draft: SocialArticleDraft? = nil,
        onPublished: ((SocialPost) -> Void)? = nil,
        editing: ArticleEditorStore.EditingContext? = nil,
        isOwner: Bool = true
    ) {
        self.client = client
        self.capabilities = capabilities
        self.isOwner = isOwner
        _store = State(initialValue: ArticleEditorStore(
            draft: draft, client: client, capabilities: capabilities, onPublished: onPublished,
            editing: editing
        ))
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            if !store.isEditing {
                modePicker
            }
            if let gate = store.publishGateMessage {
                gateBanner(gate)
            }
            if store.hasPreservedBlocks {
                gateBanner("Some parts of this article — lists, code, images or linked text — can't be changed in this editor yet. They are kept exactly as they are when you save.")
            }
            if store.isEditing && !isOwner {
                gateBanner("You're a co-author of this article. You can edit its title, text and images — only the owner can publish it, change who can see it, or delete it.")
            }
            if store.updateConflict {
                conflictBanner
            }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: ModulaSpacing.md) {
                        if store.mode == .longPost {
                            longPostEditor
                        } else {
                            articleEditor
                        }
                    }
                    .padding(.horizontal, ModulaSpacing.lg)
                    .padding(.vertical, ModulaSpacing.md)
                }
                .onChange(of: scrollTargetID) { _, id in
                    guard let id else { return }
                    proxy.scrollTo(id, anchor: .top)
                    scrollTargetID = nil
                }
            }
            bottomBar
        }
        .background(Color(.systemBackground))
        .onChange(of: headerPickerItem) { _, item in
            guard let item else { return }
            Task { await loadPickedImage(item, blockID: nil) }
        }
        .onChange(of: blockImagePickerItem) { _, item in
            guard let item, let target = blockImageTargetID else { return }
            Task { await loadPickedImage(item, blockID: target) }
        }
        .sheet(isPresented: $showsPreview) {
            ArticleReaderView(
                post: store.previewPost,
                article: store.previewArticle,
                localImages: store.previewImages
            )
        }
        .sheet(isPresented: $showsDrafts) {
            Group {
                ModulaSheet(sizing: .form) {
                    ArticleDraftsSheet { selected in
                        showsDrafts = false
                        store = ArticleEditorStore(
                            draft: selected, client: client,
                            capabilities: capabilities, onPublished: store.onPublished
                        )
                    }
                }
            }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $showsWritingDesk) {
            Group {
                ModulaSheet(sizing: .form) {
                    if store.mode == .longPost {
                        ComposerWritingDeskView(
                            initialText: store.draft.longPostText,
                            accountID: app.auth.account?.accountId,
                            currentAccountID: { app.auth.account?.accountId },
                            onApply: { store.setLongPostText($0) }
                        )
                    } else {
                        // Block structure is never flattened: title,
                        // contents, search and stats only.
                        ComposerWritingDeskView(
                            initialText: store.draft.blocks.map(\.text).filter { !$0.isEmpty }.joined(separator: "\n\n"),
                            accountID: app.auth.account?.accountId,
                            currentAccountID: { app.auth.account?.accountId },
                            currentTitle: store.draft.title,
                            onApplyTitle: { store.draft.title = $0 },
                            contents: ComposerLongWriting.contents(blocks: store.draft.blocks),
                            onSelectContents: { id in
                                showsWritingDesk = false
                                scrollTargetID = id
                            }
                        )
                    }
                }
            }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $showsShared) {
            Group {
                ModulaSheet(sizing: .form) {
                    ArticleSharedWithYouSheet(capabilities: capabilities)
                }
            }
            .modulaSheetStyle()
        }
        .accessibilityIdentifier("article.editor")
    }

    // MARK: Chrome

    private var topBar: some View {
        HStack(spacing: ModulaSpacing.sm) {
            Button("Close") {
                if !store.isEditing, store.draft.hasContent { store.saveDraft() }
                dismiss()
            }
            .accessibilityIdentifier("article.editor.close")
            Spacer()
            Text(store.isEditing ? "Edit article" : (store.mode == .longPost ? "Long post" : "New article"))
                .font(.headline)
            Spacer()
            Button("Preview") { showsPreview = true }
                .disabled(!store.draft.hasContent)
                .accessibilityIdentifier("article.editor.preview")
            Button(store.isEditing
                ? (store.isUpdating ? "Saving…" : "Save changes")
                : (store.isPublishing ? "Publishing…" : "Publish")) {
                Task {
                    if store.isEditing {
                        await store.updateArticle()
                        if store.updatedArticle != nil { dismiss() }
                    } else {
                        await store.publish()
                        if store.publishedPost != nil { dismiss() }
                    }
                }
                .font(.headline)
                .foregroundStyle(app.appearance.liveAccent)
                .disabled(!store.isValid || store.isPublishing || store.accountChangedDuringPublish)
                .accessibilityIdentifier("article.editor.saveChanges")
            } else {
                Button(store.isPublishing ? "Publishing…" : "Publish") {
                    Task {
                        await store.publish()
                        if store.publishedPost != nil { dismiss() }
                    }
                }
                .font(.headline)
                .foregroundStyle(app.appearance.liveAccent)
                .disabled(!store.isValid || store.isPublishing || store.accountChangedDuringPublish)
                .accessibilityIdentifier("article.editor.publish")
            }
            .font(.headline)
            .foregroundStyle(app.appearance.liveAccent)
            .disabled(!store.isValid || store.isPublishing || store.isUpdating || store.accountChangedDuringPublish)
            .accessibilityIdentifier("article.editor.publish")
        }
        .padding(.horizontal, ModulaSpacing.lg)
        .padding(.vertical, ModulaSpacing.sm)
    }

    private var modePicker: some View {
        ModulaSegmentedControl(
            segments: [
                .init(id: SocialArticleDraft.Mode.longPost, title: "Long post"),
                .init(id: SocialArticleDraft.Mode.article, title: "Article")
            ],
            selection: Binding(
                get: { store.mode },
                set: { store.mode = $0 }
            ),
            accessibilityLabel: "Format",
            identifier: { "article.editor.mode.\($0.rawValue)" }
        )
        .padding(.horizontal, ModulaSpacing.lg)
        .padding(.bottom, ModulaSpacing.sm)
    }

    /// The version-conflict offer: reload the server's latest version
    /// (replacing what's in this editor) — never a silent overwrite.
    private var conflictBanner: some View {
        HStack(alignment: .top, spacing: ModulaSpacing.sm) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.subheadline)
                .foregroundStyle(.orange)
                .frame(width: 28, height: 28)
                .background(Color.primary.opacity(0.06), in: Circle())
            VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                Text(store.updateError ?? "This article has changed since you opened it, so your copy is out of date.")
                    .font(.caption)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Reload latest version") {
                    Task { await store.reloadLatestArticle() }
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(app.appearance.liveAccent)
                .disabled(store.isUpdating)
                .accessibilityIdentifier("article.editor.reloadLatest")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(ModulaSpacing.sm)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
        }
        .padding(.horizontal, ModulaSpacing.lg)
        .padding(.bottom, ModulaSpacing.sm)
        .accessibilityIdentifier("article.editor.conflict")
    }

    /// A published article's header image, shown from its server URL in
    /// the editor (no local file exists for it). Remove drops it from
    /// the article on save; adding a new one goes through the picker.
    @ViewBuilder
    private func remoteHeaderImage(url: URL, header: SocialArticleDraft.ArticleDraftImage) -> some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            ModulaRemoteImage(url: url, cacheKey: "article-edit:\(header.id):header", maximumPixelSize: 1_600) { phase in
                switch phase {
                case .success(let image):
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .frame(maxWidth: .infinity)
                        .frame(height: 180)
                        .clipped()
                        .clipShape(RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous))
                case .loading:
                    RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                        .frame(height: 180)
                case .failure:
                    EmptyView()
                }
            }
            HStack {
                Text("Header image from the published article")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(role: .destructive) { store.clearHeaderImage() } label: {
                    Label("Remove", systemImage: "trash")
                        .font(.caption.weight(.semibold))
                }
                .accessibilityLabel("Remove header image")
                .accessibilityIdentifier("article.editor.remoteHeaderRemove")
            }
        }
    }

    /// An already-uploaded block image shown from its server URL.
    @ViewBuilder
    private func remoteBlockImage(url: URL, blockID: String, image: SocialArticleDraft.ArticleDraftImage) -> some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            ModulaRemoteImage(url: url, cacheKey: "article-edit:\(image.id)", maximumPixelSize: 1_600) { phase in
                switch phase {
                case .success(let loaded):
                    Image(uiImage: loaded)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous))
                case .loading:
                    RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous)
                        .fill(Color.primary.opacity(0.06))
                        .frame(height: 180)
                case .failure:
                    EmptyView()
                }
            }
            HStack {
                Spacer()
                Button(role: .destructive) { store.clearBlockImage(blockID: blockID) } label: {
                    Label("Remove image", systemImage: "trash")
                        .font(.caption.weight(.semibold))
                }
                .accessibilityLabel("Remove image")
            }
        }
    }

    private func gateBanner(_ message: String) -> some View {
        HStack(alignment: .top, spacing: ModulaSpacing.sm) {
            Image(systemName: "info.circle.fill")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .frame(width: 28, height: 28)
                .background(Color.primary.opacity(0.06), in: Circle())
            Text(message)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(ModulaSpacing.sm)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
        }
        .padding(.horizontal, ModulaSpacing.lg)
        .padding(.bottom, ModulaSpacing.sm)
        .accessibilityIdentifier("article.editor.gate")
    }

    private var bottomBar: some View {
        VStack(spacing: 4) {
            if let error = store.publishError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("article.editor.error")
            }
            if let error = store.updateError, !store.updateConflict {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("article.editor.updateError")
            }
            HStack(spacing: ModulaSpacing.xs) {
                // A time earned before the lock is hidden too: beside
                // the not-saved-here copy it would read as the same
                // false confirmation.
                if let savedAt = draftSavedAt, !store.accountChangedDuringPublish {
                    Label("Saved \(savedAt, style: .time)", systemImage: "checkmark.circle.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if store.mode == .longPost {
                    Text("\(store.longPostCharCount) / 10,000")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(store.longPostOverLimit ? .red : .secondary)
                        .accessibilityIdentifier("article.editor.charCount")
                } else {
                    Text("\(store.articleCharCount) / 100,000")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("article.editor.charCount")
                }
            }
            HStack(spacing: ModulaSpacing.xs) {
                Button { showsWritingDesk = true } label: {
                    footerToolLabel("Moliboo desk", systemImage: "pawprint")
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("article.editor.desk")
                if !store.isEditing {
                    Button { showsDrafts = true } label: {
                        footerToolLabel("Drafts", systemImage: "tray.full")
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("article.editor.drafts")
                }
                Button { showsShared = true } label: {
                    footerToolLabel("Shared", systemImage: "person.2")
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("article.editor.shared")
                Button {
                    // Only a real write earns the Saved time: on an
                    // editor locked by an account change the save
                    // writes nothing, and confirming it would invite
                    // closing in the belief the previous account's
                    // draft was kept here.
                    if store.saveDraft() { draftSavedAt = Date() }
                } label: {
                    footerToolLabel("Save draft", systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.plain)
                .disabled(store.accountChangedDuringPublish)
                .accessibilityIdentifier("article.editor.saveDraft")
            }
        }
        .padding(.horizontal, ModulaSpacing.lg)
        .padding(.vertical, ModulaSpacing.sm)
        .background(Color(.systemBackground))
        .overlay(alignment: .top) {
            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(height: 1)
        }
    }

    /// One glass pill of the footer toolbar: icon + label, equal width,
    /// so Desk / Drafts / Save read as one designed tool row.
    private func footerToolLabel(_ title: String, systemImage: String) -> some View {
        Label(title, systemImage: systemImage)
            .font(.footnote.weight(.semibold))
            .lineLimit(1)
            .frame(maxWidth: .infinity)
            .frame(minHeight: 42)
            .contentShape(Capsule())
            .modulaGlass(in: Capsule())
    }

    // MARK: Long post

    private var longPostEditor: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            Text("Long posts hold up to 10,000 characters — the Threads Snippets model. Readers see it with a reading time and a Show more, like any long text post.")
                .font(.caption)
                .foregroundStyle(.secondary)
            TextEditor(text: Binding(
                get: { store.draft.longPostText },
                set: { store.setLongPostText($0) }
            ))
            .font(.system(.body, design: writingDesign))
            .lineSpacing(writingSurface.lineSpacing)
            .frame(minHeight: 320)
            .scrollContentBackground(.hidden)
            .background(writingSurface.background(scheme: scheme) ?? Color.primary.opacity(0.04))
            .clipShape(RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous))
            .modulaWritingTools(.longForm(text: store.draft.longPostText))
            .accessibilityIdentifier("article.editor.longPostText")
            .accessibilityLabel("Long post text")
            if !store.draft.longPostText.isEmpty {
                let minutes = PostReadingTime.minutes(for: store.draft.longPostText)
                if let minutes {
                    Text("\(minutes) min read")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("article.editor.readingTime")
                }
            }
            audiencePicker
        }
    }

    private var audiencePicker: some View {
        ModulaSegmentedControl(
            segments: AudienceSelection.allCases.map { audience in
                .init(id: audience, title: audience.title)
            },
            selection: Binding(
                get: { store.audience },
                set: { store.audience = $0 }
            ),
            accessibilityLabel: "Who can see this",
            identifier: { "article.editor.audience.\($0.rawValue)" }
        )
    }

    // MARK: Article

    private var articleEditor: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.md) {
            VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                TextField("Title", text: Binding(
                    get: { store.draft.title },
                    set: { store.draft.title = $0 }
                ), axis: .vertical)
                .font(.system(.title, design: writingDesign, weight: .bold))
                .modulaWritingTools(.limited)
                .accessibilityIdentifier("article.editor.title")
                TextField("Subtitle (optional)", text: Binding(
                    get: { store.draft.subtitle },
                    set: { store.draft.subtitle = $0 }
                ), axis: .vertical)
                .font(.system(.body, design: writingDesign))
                .foregroundStyle(.secondary)
                .modulaWritingTools(.limited)
                .accessibilityIdentifier("article.editor.subtitle")
            }
            .padding(.top, ModulaSpacing.xs)
            headerImageEditor
            ForEach(Array(store.draft.blocks.enumerated()), id: \.element.id) { _, block in
                blockEditor(block).id(block.id)
            }
            addBlockMenu(after: nil)
            if !store.isEditing {
                // PATCH /v1/posts/:id/article has no audience field —
                // an edit never changes who can see the article.
                audiencePicker
            }
            HStack(alignment: .top, spacing: ModulaSpacing.xs) {
                Image(systemName: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("Formatting: **bold**, _italic_ and `code` work inside paragraph and quote text. Writing Tools, where your device offers them, leave quotes and code alone.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
        }
    }

    private var headerImageEditor: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            if let header = store.draft.headerImage, store.images[header.id] == nil,
               let remoteURL = header.remoteURLString.flatMap(URL.init(string:)) {
                // A-N6: a published article's header, resolved by the
                // server to a URL — shown as-is until it is replaced
                // or removed here.
                ModulaRemoteImage(url: remoteURL, cacheKey: "article-editor-header:\(header.id)", maximumPixelSize: 1_200) { phase in
                    switch phase {
                    case .success(let image):
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .frame(maxWidth: .infinity)
                            .frame(height: 180)
                            .clipped()
                            .clipShape(RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous))
                    case .loading:
                        RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous)
                            .fill(Color.primary.opacity(0.06))
                            .frame(height: 180)
                    case .failure:
                        EmptyView()
                    }
                }
                TextField("Header image description (alt text)", text: Binding(
                    get: { store.draft.headerImage?.altText ?? "" },
                    set: { store.setAltText(imageID: header.id, text: $0) }
                ))
                .font(.caption)
                .modulaWritingTools(.disabled)
                .padding(.horizontal, ModulaSpacing.sm)
                .padding(.vertical, ModulaSpacing.xs)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: ModulaRadius.control, style: .continuous))
                HStack {
                    Spacer()
                    Button(role: .destructive) { store.clearHeaderImage() } label: {
                        Label("Remove header image", systemImage: "trash")
                            .font(.caption.weight(.semibold))
                    }
                    .accessibilityLabel("Remove header image")
                }
            } else if let header = store.draft.headerImage, let image = store.images[header.id] {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: .infinity)
                    .frame(height: 180)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous))
                    .overlay(alignment: .topTrailing) {
                        HStack(spacing: ModulaSpacing.xs) {
                            PhotosPicker(selection: $headerPickerItem, matching: .images) {
                                Image(systemName: "arrow.triangle.2.circlepath")
                                    .font(.system(size: 15, weight: .semibold))
                                    .frame(width: 36, height: 36)
                                    .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .modulaGlass(in: Circle())
                            .accessibilityLabel("Replace header image")
                            .accessibilityIdentifier("article.editor.headerPicker")
                            ModulaGlassIconButton(
                                title: "Remove header image",
                                systemImage: "trash",
                                size: 36,
                                foreground: .red
                            ) { store.clearHeaderImage() }
                        }
                        .padding(ModulaSpacing.sm)
                    }
                TextField("Header image description (alt text)", text: Binding(
                    get: { store.draft.headerImage?.altText ?? "" },
                    set: { store.setAltText(imageID: header.id, text: $0) }
                ))
                .font(.caption)
                .modulaWritingTools(.disabled)
                .padding(.horizontal, ModulaSpacing.sm)
                .padding(.vertical, ModulaSpacing.xs)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: ModulaRadius.control, style: .continuous))
                .accessibilityIdentifier("article.editor.headerAltText")
            } else if let header = store.draft.headerImage, let remote = header.remoteURLString, let url = URL(string: remote) {
                remoteHeaderImage(url: url, header: header)
            } else {
                PhotosPicker(selection: $headerPickerItem, matching: .images) {
                    VStack(spacing: ModulaSpacing.xs) {
                        Image(systemName: "photo.on.rectangle.angled")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                        Text("Add header image")
                            .font(.subheadline.weight(.semibold))
                        Text("Shown at the top of your article")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, ModulaSpacing.lg)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous)
                            .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [6, 4]))
                            .foregroundStyle(Color.secondary.opacity(0.35))
                    }
                    .contentShape(RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("article.editor.headerPicker")
            }
        }
    }

    @ViewBuilder
    private func blockEditor(_ block: SocialArticleDraft.ArticleDraftBlock) -> some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            HStack(spacing: ModulaSpacing.xs) {
                Menu {
                    Button("Paragraph") { store.setBlockKind(id: block.id, kind: "paragraph") }
                    Button("Heading 1") { store.setBlockKind(id: block.id, kind: "heading1") }
                    Button("Heading 2") { store.setBlockKind(id: block.id, kind: "heading2") }
                    Button("Heading 3") { store.setBlockKind(id: block.id, kind: "heading3") }
                    Button("Quote") { store.setBlockKind(id: block.id, kind: "quote") }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: blockKindIcon(block.kind))
                        Text(blockKindLabel(block.kind))
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, ModulaSpacing.sm)
                    .padding(.vertical, 6)
                    .background(Color.primary.opacity(0.06), in: Capsule())
                    .contentShape(Capsule())
                }
                .disabled(block.kind == "image" || block.kind == "divider")
                Spacer()
                blockToolButton(systemImage: "chevron.up", label: "Move block up") {
                    store.moveBlock(id: block.id, earlier: true)
                }
                .disabled(store.draft.blocks.first?.id == block.id)
                blockToolButton(systemImage: "chevron.down", label: "Move block down") {
                    store.moveBlock(id: block.id, earlier: false)
                }
                .disabled(store.draft.blocks.last?.id == block.id)
                blockToolButton(systemImage: "trash", label: "Delete block", destructive: true) {
                    store.removeBlock(id: block.id)
                }
            }
            switch block.kind {
            case "divider":
                Divider()
            case "image":
                if let image = block.image, store.images[image.id] == nil,
                   let remoteURL = image.remoteURLString.flatMap(URL.init(string:)) {
                    // A-N6: a published article's image block, shown
                    // from its resolved URL until replaced or removed.
                    ModulaRemoteImage(url: remoteURL, cacheKey: "article-editor-block:\(image.id)", maximumPixelSize: 1_200) { phase in
                        switch phase {
                        case .success(let loaded):
                            Image(uiImage: loaded)
                                .resizable()
                                .scaledToFit()
                                .frame(maxWidth: .infinity)
                                .clipShape(RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous))
                        case .loading:
                            RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous)
                                .fill(Color.primary.opacity(0.06))
                                .frame(height: 160)
                        case .failure:
                            EmptyView()
                        }
                    }
                    TextField("Image description (alt text)", text: Binding(
                        get: { block.image?.altText ?? "" },
                        set: { store.setAltText(imageID: image.id, text: $0) }
                    ))
                    .font(.caption)
                    .modulaWritingTools(.disabled)
                    .padding(.horizontal, ModulaSpacing.sm)
                    .padding(.vertical, ModulaSpacing.xs)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: ModulaRadius.control, style: .continuous))
                    HStack {
                        Spacer()
                        Button(role: .destructive) { store.clearBlockImage(blockID: block.id) } label: {
                            Label("Remove image", systemImage: "trash")
                                .font(.caption.weight(.semibold))
                        }
                        .accessibilityLabel("Remove image")
                    }
                } else if let image = block.image, let uiImage = store.images[image.id] {
                    Image(uiImage: uiImage)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous))
                    TextField("Image description (alt text)", text: Binding(
                        get: { block.image?.altText ?? "" },
                        set: { store.setAltText(imageID: image.id, text: $0) }
                    ))
                    .font(.caption)
                    .modulaWritingTools(.disabled)
                    .padding(.horizontal, ModulaSpacing.sm)
                    .padding(.vertical, ModulaSpacing.xs)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: ModulaRadius.control, style: .continuous))
                    HStack {
                        Spacer()
                        Button(role: .destructive) { store.clearBlockImage(blockID: block.id) } label: {
                            Label("Remove image", systemImage: "trash")
                                .font(.caption.weight(.semibold))
                        }
                        .accessibilityLabel("Remove image")
                    }
                } else if let image = block.image, let remote = image.remoteURLString, let url = URL(string: remote) {
                    remoteBlockImage(url: url, blockID: block.id, image: image)
                } else {
                    PhotosPicker(
                        selection: Binding(
                            get: { blockImageTargetID == block.id ? blockImagePickerItem : nil },
                            set: { newValue in
                                blockImageTargetID = block.id
                                blockImagePickerItem = newValue
                            }
                        ),
                        matching: .images
                    ) {
                        VStack(spacing: ModulaSpacing.xs) {
                            Image(systemName: "photo.on.rectangle.angled")
                                .font(.title3)
                                .foregroundStyle(.secondary)
                            Text("Choose image")
                                .font(.subheadline.weight(.semibold))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, ModulaSpacing.md)
                        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous)
                                .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [6, 4]))
                                .foregroundStyle(Color.secondary.opacity(0.35))
                        }
                        .contentShape(RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("article.editor.blockImagePicker")
                }
            default:
                TextField(blockPlaceholder(block.kind), text: Binding(
                    get: { block.text },
                    set: { store.updateBlockText(id: block.id, text: $0) }
                ), axis: .vertical)
                .font(blockFont(block.kind))
                .lineSpacing(writingSurface.lineSpacing)
                .modulaWritingTools(blockWritingTools(block))
                .accessibilityIdentifier("article.editor.blockText")
            }
        }
        .padding(ModulaSpacing.sm)
        .background(writingSurface.background(scheme: scheme) ?? Color.primary.opacity(0.03))
        .clipShape(RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
        }
        .overlay(alignment: .leading) {
            if block.kind == "quote" {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(Color.secondary.opacity(0.45))
                    .frame(width: 3)
                    .padding(.vertical, ModulaSpacing.sm)
                    .padding(.leading, 5)
            }
        }
    }

    /// One small circular tool on a block card's header row. Destructive
    /// tools carry the red on the icon only, never on the whole control.
    private func blockToolButton(
        systemImage: String,
        label: String,
        destructive: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.caption.weight(.semibold))
                .foregroundStyle(destructive ? Color.red : Color.primary)
                .frame(width: 30, height: 30).frame(minWidth: 44, minHeight: 44).contentShape(Circle())
                .background(Color.primary.opacity(0.05), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func blockKindIcon(_ kind: String) -> String {
        switch kind {
        case "heading1", "heading2", "heading3": "textformat.size"
        case "quote": "quote.opening"
        case "image": "photo"
        case "divider": "minus"
        default: "text.alignleft"
        }
    }

    private func addBlockMenu(after id: String?) -> some View {
        Menu {
            Button("Paragraph") { store.addBlock(kind: "paragraph", after: id) }
            Button("Heading") { store.addBlock(kind: "heading2", after: id) }
            Button("Quote") { store.addBlock(kind: "quote", after: id) }
            Button("Image") { store.addBlock(kind: "image", after: id) }
            Button("Divider") { store.addBlock(kind: "divider", after: id) }
        } label: {
            Label("Add block", systemImage: "plus.circle")
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous)
                        .strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [6, 4]))
                        .foregroundStyle(Color.secondary.opacity(0.35))
                }
                .contentShape(RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous))
        }
        .accessibilityIdentifier("article.editor.addBlock")
    }

    /// Find 560: a quote is somebody else's words and alt text is an
    /// exact description, so neither is ever offered; headings get the
    /// limited tool; a paragraph holding code or a reference gets none,
    /// because a SwiftUI field cannot protect part of itself.
    private func blockWritingTools(_ block: SocialArticleDraft.ArticleDraftBlock) -> ModulaWritingToolsPolicy {
        switch block.kind {
        case "quote": .disabled
        case "heading1", "heading2", "heading3": .limited
        default: .longForm(text: block.text)
        }
    }

    private func blockKindLabel(_ kind: String) -> String {
        switch kind {
        case "heading1": "Heading 1"
        case "heading2": "Heading 2"
        case "heading3": "Heading 3"
        case "quote": "Quote"
        case "image": "Image"
        case "divider": "Divider"
        default: "Paragraph"
        }
    }

    private func blockPlaceholder(_ kind: String) -> String {
        switch kind {
        case "heading1", "heading2", "heading3": "Heading"
        case "quote": "Quote"
        default: "Write…"
        }
    }

    private func blockFont(_ kind: String) -> Font {
        switch kind {
        case "heading1": .system(.title2, design: writingDesign, weight: .bold)
        case "heading2": .system(.title3, design: writingDesign, weight: .bold)
        case "heading3": .system(.headline, design: writingDesign, weight: .bold)
        case "quote": .system(.body, design: writingDesign).italic()
        default: .system(.body, design: writingDesign)
        }
    }

    private func loadPickedImage(_ item: PhotosPickerItem, blockID: String?) async {
        guard let data = try? await item.loadTransferable(type: Data.self) else { return }
        let type = item.supportedContentTypes.first(where: { $0.conforms(to: .image) }) ?? .jpeg
        let mimeType = type.preferredMIMEType ?? "image/jpeg"
        if let blockID {
            store.setBlockImage(blockID: blockID, data: data, mimeType: mimeType)
            blockImagePickerItem = nil
            blockImageTargetID = nil
        } else {
            store.setHeaderImage(data: data, mimeType: mimeType)
            headerPickerItem = nil
        }
    }
}

// MARK: - Saved drafts sheet

private struct ArticleDraftsSheet: View {
    var onSelect: (SocialArticleDraft) -> Void
    @State private var drafts: [SocialArticleDraft] = ArticleDraftStore.loadAll()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ModulaSheetHeader("Article drafts", subtitle: drafts.isEmpty ? "No saved drafts yet." : "\(drafts.count) saved")
            if drafts.isEmpty {
                VStack(spacing: ModulaSpacing.sm) {
                    Image(systemName: "tray")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                    Text("No saved drafts yet")
                        .font(.headline)
                    Text("Drafts you save in the editor are kept on this device and will be waiting here.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, ModulaSpacing.lg)
                .padding(.vertical, ModulaSpacing.xl)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                        ForEach(drafts) { draft in
                            HStack(spacing: ModulaSpacing.sm) {
                                Button {
                                    onSelect(draft)
                                } label: {
                                    HStack(spacing: ModulaSpacing.sm) {
                                        Image(systemName: draft.mode == .longPost ? "text.alignleft" : "doc.text")
                                            .font(.subheadline)
                                            .foregroundStyle(.secondary)
                                            .frame(width: 36, height: 36)
                                            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: ModulaRadius.control, style: .continuous))
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(draft.previewTitle)
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(.primary)
                                                .lineLimit(1)
                                            Text("\(draft.mode == .longPost ? "Long post" : "Article") · \(draft.updatedAt, style: .relative) ago")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                Button(role: .destructive) {
                                    ArticleDraftStore.delete(id: draft.id)
                                    drafts = ArticleDraftStore.loadAll()
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.subheadline)
                                        .foregroundStyle(.red)
                                        .frame(width: 36, height: 36)
                                        .background(Color.primary.opacity(0.05), in: Circle())
                                        .contentShape(Circle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("Delete draft")
                            }
                            .padding(ModulaSpacing.sm)
                            .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous)
                                    .strokeBorder(Color.primary.opacity(0.05), lineWidth: 1)
                            }
                        }
                    }
                    .padding(.horizontal, ModulaSpacing.lg)
                    .padding(.bottom, ModulaSpacing.lg)
                }
            }
        }
    }
}
