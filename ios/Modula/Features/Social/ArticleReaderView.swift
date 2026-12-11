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
    var textScale: CGFloat = 1.0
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

    var textScales: [CGFloat] { [0.9, 1.0, 1.15, 1.3] }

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
        .sheet(isPresented: $showsShare) {
            Group {
                ModulaSheet(sizing: .form) {
                    ArticleShareSheet(post: post, article: article) { copied in
                        if copied { model.copiedTick &+= 1 }
                        showsShare = false
                    }
                }
            }
            .modulaSheetStyle()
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
                .font(.system(size: 28 * model.textScale, weight: .bold, design: app.appearance.fontDesign))
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("article.reader.title")
            if let subtitle = article.subtitle, !subtitle.isEmpty {
                Text(subtitle)
                    .font(.system(size: 17 * model.textScale, design: app.appearance.fontDesign))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if article.isSummaryOnly, !article.excerpt.isEmpty {
                // Summary-only (full body still loading or unavailable):
                // show the server excerpt rather than an empty page.
                Text(article.excerpt)
                    .font(.system(size: 17 * model.textScale, design: app.appearance.fontDesign))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("article.reader.excerpt")
            }
            HStack(spacing: ModulaSpacing.xs) {
                if let author = post.author {
                    Text(author.displayName)
                        .font(.subheadline.weight(.semibold))
                }
                Text("· \(ActivityRelativeTime.string(from: post.createdAt))")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Text("· \(article.readingLabel)")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("article.reader.readingTime")
            }
            if model.hasSavedPosition {
                Button("Continue reading") { model.jump(to: model.topBlock ?? 0) }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(app.appearance.liveAccent)
                    .accessibilityIdentifier("article.reader.continue")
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
                    .font(.system(size: 17 * model.textScale, design: app.appearance.fontDesign))
                    .lineSpacing(6 * model.textScale)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, ModulaSpacing.lg)
                    .padding(.vertical, 7)
            case .heading(let level, let spans):
                let size: CGFloat = level == 1 ? 24 : level == 2 ? 20 : 17
                Text(spans.plainText)
                    .font(.system(size: size * model.textScale, weight: .bold, design: app.appearance.fontDesign))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, ModulaSpacing.lg)
                    .padding(.top, level == 1 ? 22 : 16)
                    .padding(.bottom, 6)
            case .quote(let spans):
                HStack(spacing: ModulaSpacing.sm) {
                    Capsule().fill(app.appearance.liveAccent).frame(width: 3)
                    Text(spans.attributedString)
                        .font(.system(size: 17 * model.textScale, design: app.appearance.fontDesign).italic())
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
                            Text(ordered ? "\(itemIndex + 1)." : "•").font(.system(size: 17 * model.textScale))
                            Text(item.attributedString)
                                .font(.system(size: 17 * model.textScale, design: app.appearance.fontDesign))
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                .padding(.horizontal, ModulaSpacing.lg)
                .padding(.vertical, 7)
            case .code(let text, _):
                Text(text)
                    .font(.system(size: 14 * model.textScale, design: .monospaced))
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
                        // The full-article DTO returns in-body image blocks
                        // with an attachmentId but no resolved URL (only the
                        // header image resolves). Show an honest placeholder
                        // instead of a silent gap until the server resolves
                        // block URLs.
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

    private var footer: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            Divider()
            HStack(spacing: ModulaSpacing.md) {
                Label("\(post.likeCount) reactions", systemImage: "heart")
                Label("\(post.replyCount) comments", systemImage: "text.bubble")
                Label("\(post.repostCount) reposts", systemImage: "repeat")
            }
            .font(.subheadline)
            .foregroundStyle(.secondary)
            Button("Copy article link") {
                UIPasteboard.general.string = post.shareURL.absoluteString
                model.copiedTick &+= 1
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
                    ForEach(model.textScales, id: \.self) { scale in
                        Button(scale == 0.9 ? "Small" : scale == 1.0 ? "Default" : scale == 1.15 ? "Large" : "Largest") {
                            model.textScale = scale
                        }
                        .font(.caption.weight(model.textScale == scale ? .bold : .regular))
                        .foregroundStyle(model.textScale == scale ? app.appearance.liveAccent : .primary)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(model.textScale == scale ? app.appearance.liveAccent.opacity(0.12) : Color.clear)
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

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ModulaSheetHeader("Share article", subtitle: article.title.isEmpty ? nil : ModulaRichText.plainText(article.title))
            VStack(alignment: .leading, spacing: 4) {
                ShareLink(item: post.shareURL) {
                    Label("Share link", systemImage: "square.and.arrow.up")
                }
                .padding(.vertical, 8)
                Button {
                    UIPasteboard.general.string = post.shareURL.absoluteString
                    onDone(true)
                } label: {
                    Label("Copy link", systemImage: "link")
                }
                .padding(.vertical, 8)
                Button {
                    UIPasteboard.general.string = article.plainText
                    onDone(true)
                } label: {
                    Label("Copy article text", systemImage: "doc.on.doc")
                }
                .padding(.vertical, 8)
                .disabled(article.plainText.isEmpty)
            }
            .padding(.horizontal, ModulaSpacing.md)
            .padding(.bottom, ModulaSpacing.lg)
        }
    }
}
