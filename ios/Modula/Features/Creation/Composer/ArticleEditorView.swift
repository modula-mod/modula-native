import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Article / long-post editor (P12)
//
// Two modes in one editor, matching the FEATURES.md build order: a 10,000-char
// "long post" (Threads Snippets model) and a full Article (title, subtitle,
// header image, heading / paragraph / quote / image / divider blocks, **bold**
// and _italic_ markup inside paragraph text). Preview opens the same immersive
// reader the feed uses. Publish is gated on the server type shipping — until
// then the editor is fully usable and drafts save on device.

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
    /// Slice B: Moliboo desk, contents and chapters.
    @State private var showsWritingDesk = false
    @State private var scrollTargetID: String?
    @State private var headerPickerItem: PhotosPickerItem?
    @State private var blockImagePickerItem: PhotosPickerItem?
    @State private var blockImageTargetID: String?
    @State private var draftSavedAt: Date?

    init(
        client: GreenfieldClient,
        capabilities: PostBackendCapabilities,
        draft: SocialArticleDraft? = nil,
        onPublished: ((SocialPost) -> Void)? = nil
    ) {
        self.client = client
        self.capabilities = capabilities
        _store = State(initialValue: ArticleEditorStore(
            draft: draft, client: client, capabilities: capabilities, onPublished: onPublished
        ))
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            modePicker
            if let gate = store.publishGateMessage {
                gateBanner(gate)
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
        .accessibilityIdentifier("article.editor")
    }

    // MARK: Chrome

    private var topBar: some View {
        HStack(spacing: ModulaSpacing.sm) {
            Button("Close") {
                if store.draft.hasContent { store.saveDraft() }
                dismiss()
            }
            .accessibilityIdentifier("article.editor.close")
            Spacer()
            Text(store.mode == .longPost ? "Long post" : "New article")
                .font(.headline)
            Spacer()
            Button("Preview") { showsPreview = true }
                .disabled(!store.draft.hasContent)
                .accessibilityIdentifier("article.editor.preview")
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

    private func gateBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "info.circle")
            Text(message)
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, ModulaSpacing.lg)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.04))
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
            HStack {
                Button("Moliboo desk") { showsWritingDesk = true }
                    .accessibilityIdentifier("article.editor.desk")
                Button("Drafts") { showsDrafts = true }
                    .accessibilityIdentifier("article.editor.drafts")
                Button("Save draft") {
                    // Only a real write earns the Saved time: on an
                    // editor locked by an account change the save
                    // writes nothing, and confirming it would invite
                    // closing in the belief the previous account's
                    // draft was kept here.
                    if store.saveDraft() { draftSavedAt = Date() }
                }
                .disabled(store.accountChangedDuringPublish)
                .accessibilityIdentifier("article.editor.saveDraft")
                // A time earned before the lock is hidden too: beside
                // the not-saved-here copy it would read as the same
                // false confirmation.
                if let savedAt = draftSavedAt, !store.accountChangedDuringPublish {
                    Text("Saved \(savedAt, style: .time)")
                        .font(.caption)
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
        }
        .padding(.horizontal, ModulaSpacing.lg)
        .padding(.vertical, ModulaSpacing.sm)
        .background(Color(.systemBackground))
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
            .font(.system(.subheadline, design: writingDesign))
            .foregroundStyle(.secondary)
            .modulaWritingTools(.limited)
            .accessibilityIdentifier("article.editor.subtitle")
            headerImageEditor
            Divider()
            ForEach(Array(store.draft.blocks.enumerated()), id: \.element.id) { _, block in
                blockEditor(block).id(block.id)
            }
            addBlockMenu(after: nil)
            audiencePicker
            Text("Formatting: **bold**, _italic_ and `code` work inside paragraph and quote text. Writing Tools, where your device offers them, leave quotes and code alone.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var headerImageEditor: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let header = store.draft.headerImage, let image = store.images[header.id] {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(maxWidth: .infinity)
                    .frame(height: 180)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous))
                TextField("Header image description (alt text)", text: Binding(
                    get: { store.draft.headerImage?.altText ?? "" },
                    set: { store.setAltText(imageID: header.id, text: $0) }
                ))
                .font(.caption)
                .modulaWritingTools(.disabled)
                .accessibilityIdentifier("article.editor.headerAltText")
                Button("Remove header image", role: .destructive) { store.clearHeaderImage() }
                    .font(.caption)
            } else {
                PhotosPicker(selection: $headerPickerItem, matching: .images) {
                    Label("Add header image", systemImage: "photo")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Color.primary.opacity(0.04))
                        .clipShape(RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous))
                }
                .accessibilityIdentifier("article.editor.headerPicker")
            }
        }
    }

    @ViewBuilder
    private func blockEditor(_ block: SocialArticleDraft.ArticleDraftBlock) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Menu {
                    Button("Paragraph") { store.setBlockKind(id: block.id, kind: "paragraph") }
                    Button("Heading 1") { store.setBlockKind(id: block.id, kind: "heading1") }
                    Button("Heading 2") { store.setBlockKind(id: block.id, kind: "heading2") }
                    Button("Heading 3") { store.setBlockKind(id: block.id, kind: "heading3") }
                    Button("Quote") { store.setBlockKind(id: block.id, kind: "quote") }
                } label: {
                    Label(blockKindLabel(block.kind), systemImage: "chevron.down")
                        .font(.caption.weight(.semibold))
                }
                .disabled(block.kind == "image" || block.kind == "divider")
                Spacer()
                Button { store.moveBlock(id: block.id, earlier: true) } label: {
                    Image(systemName: "chevron.up")
                }
                .accessibilityLabel("Move block up")
                .disabled(store.draft.blocks.first?.id == block.id)
                Button { store.moveBlock(id: block.id, earlier: false) } label: {
                    Image(systemName: "chevron.down")
                }
                .accessibilityLabel("Move block down")
                .disabled(store.draft.blocks.last?.id == block.id)
                Button(role: .destructive) { store.removeBlock(id: block.id) } label: {
                    Image(systemName: "trash")
                }
                .accessibilityLabel("Delete block")
            }
            switch block.kind {
            case "divider":
                Divider()
            case "image":
                if let image = block.image, let uiImage = store.images[image.id] {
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
                    Button("Remove image", role: .destructive) { store.clearBlockImage(blockID: block.id) }
                        .font(.caption)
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
                        Label("Choose image", systemImage: "photo")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(Color.primary.opacity(0.04))
                            .clipShape(RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous))
                    }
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
        .padding(10)
        .background(writingSurface.background(scheme: scheme) ?? Color.primary.opacity(0.03))
        .clipShape(RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous))
    }

    private func addBlockMenu(after id: String?) -> some View {
        Menu {
            Button("Paragraph") { store.addBlock(kind: "paragraph", after: id) }
            Button("Heading") { store.addBlock(kind: "heading2", after: id) }
            Button("Quote") { store.addBlock(kind: "quote", after: id) }
            Button("Image") { store.addBlock(kind: "image", after: id) }
            Button("Divider") { store.addBlock(kind: "divider", after: id) }
        } label: {
            Label("Add block", systemImage: "plus")
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
                .background(Color.primary.opacity(0.04))
                .clipShape(RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous))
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
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(drafts) { draft in
                        HStack {
                            Button {
                                onSelect(draft)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(draft.previewTitle)
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Text("\(draft.mode == .longPost ? "Long post" : "Article") · \(draft.updatedAt, style: .relative) ago")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .buttonStyle(.plain)
                            Button(role: .destructive) {
                                ArticleDraftStore.delete(id: draft.id)
                                drafts = ArticleDraftStore.loadAll()
                            } label: {
                                Image(systemName: "trash")
                            }
                            .accessibilityLabel("Delete draft")
                        }
                        .padding(.horizontal, ModulaSpacing.md)
                        .padding(.vertical, 8)
                    }
                }
                .padding(.bottom, ModulaSpacing.lg)
            }
        }
    }
}
