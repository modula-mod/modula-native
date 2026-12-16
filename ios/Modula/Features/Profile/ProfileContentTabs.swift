import UIKit
import SwiftUI

// MARK: - Profile content tabs (Posts / Modules / Links)

enum ProfileContentTab: String, CaseIterable, Identifiable, Hashable {
    case posts, modules, links
    var id: String { rawValue }

    var title: String {
        switch self {
        case .posts: "Posts"
        case .modules: "Modules"
        case .links: "Links"
        }
    }

    var symbol: String {
        switch self {
        case .posts: "square.grid.2x2"
        case .modules: "shippingbox"
        case .links: "link"
        }
    }
}

enum ProfilePostLayout: String, CaseIterable, Identifiable, Hashable {
    case grid, list
    /// Find 444: the optional circle media canvas. The grid and the list
    /// stay equal and complete; this is exploration, never the only way in.
    case circles
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .grid: "square.grid.3x3"
        case .list: "list.bullet.below.rectangle"
        case .circles: "circles.hexagongrid"
        }
    }
    var title: String {
        switch self {
        case .grid: "Grid"
        case .list: "List"
        case .circles: "Circles"
        }
    }
}

/// Grid / list switch for the posts tab.
struct ProfilePostLayoutToggle: View {
    @Binding var layout: ProfilePostLayout
    var tint: Color

    @AppStorage(ModulaGridSize.storageKey) private var gridSizeRaw = ModulaGridSize.standard.rawValue
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @State private var panelOpen = false

    private var reduce: Bool { ModulaEffectGate.reduceMotion(systemReduceMotion) }

    var body: some View {
        HStack(spacing: ModulaSpacing.xs) {
            // Grid size (Large / Standard / Compact): tiles stay square, columns follow the width.
            if layout == .grid {
                gridSizeButton
            }
            ModulaSegmentedControl(segments: ProfilePostLayout.allCases.map {
                .init(id: $0, title: $0.title, systemImage: $0.symbol)
            }, selection: $layout, compact: true, accessibilityLabel: "Post layout",
               identifier: { "profile.posts.layout.\($0.title)" })
            .frame(width: CGFloat(ProfilePostLayout.allCases.count) * 46)
            .accessibilityIdentifier("profile.posts.layout")
        }
        .onChange(of: layout) { _, new in
            // The size panel only exists for the grid; switching to list closes it.
            if new != .grid, panelOpen { panelOpen = false }
        }
    }

    /// The grid-size button: same capsule, icon and `profile.posts.grid-size`
    /// identifier as the old system Menu label, but it grows a custom glass
    /// panel out of itself instead of popping a Menu (a Menu cannot morph).
    private var gridSizeButton: some View {
        Button {
            withAnimation(reduce ? nil : .snappy(duration: 0.28)) { panelOpen.toggle() }
        } label: {
            Image(systemName: "square.grid.3x3.square")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .frame(width: ModulaLayout.minimumTouch, height: 36)
                .modulaGlass(in: Capsule(), interactive: true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Grid size")
        .accessibilityValue(ModulaGridSize(rawValue: gridSizeRaw)?.title ?? "Standard")
        .accessibilityIdentifier("profile.posts.grid-size")
        // Tap-outside catcher: a clear sheet centred on the button, large enough
        // to cover the screen; it sits under the panel, so rows still receive taps.
        .overlay {
            if panelOpen {
                Color.clear
                    .frame(width: 4000, height: 4000)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        withAnimation(reduce ? nil : .snappy(duration: 0.28)) { panelOpen = false }
                    }
                    .accessibilityHidden(true)
            }
        }
        .overlay(alignment: .topTrailing) {
            if panelOpen {
                gridSizePanel
                    .offset(y: 44)
                    .transition(.scale(scale: 0.92, anchor: .topTrailing).combined(with: .opacity))
            }
        }
        .animation(reduce ? nil : .snappy(duration: 0.28), value: panelOpen)
    }

    /// The three sizes — same rows and checkmark the system Menu showed, in the
    /// same glass capsule language as the segmented control; grows out of the
    /// button (scale from its top-trailing anchor + fade) and collapses the same way.
    private var gridSizePanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(ModulaGridSize.allCases) { size in
                let selected = size.rawValue == gridSizeRaw
                Button {
                    withAnimation(reduce ? nil : .snappy(duration: 0.28)) {
                        gridSizeRaw = size.rawValue
                        panelOpen = false
                    }
                    HapticEngine.shared.play(.selection)
                } label: {
                    HStack(spacing: ModulaSpacing.sm) {
                        Text(size.title)
                            .font(.subheadline.weight(selected ? .semibold : .regular))
                            .foregroundStyle(.primary)
                        Spacer()
                        if selected {
                            Image(systemName: "checkmark")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                        }
                    }
                    .padding(.horizontal, ModulaSpacing.md)
                    .frame(width: 200, alignment: .leading)
                    .frame(minHeight: ModulaLayout.minimumTouch)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(size.title)
                .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
                .accessibilityIdentifier("profile.posts.grid-size.\(size.rawValue)")
                if size != ModulaGridSize.allCases.last {
                    Divider().opacity(0.35).padding(.horizontal, ModulaSpacing.md)
                }
            }
        }
        .padding(.vertical, 4)
        .modulaGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: false)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Grid size")
        .accessibilityIdentifier("profile.posts.grid-size.panel")
        .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
    }
}

/// Three-column grid of real posts: media thumbnails, or tinted text cards.
struct ProfilePostGrid: View {
    let posts: [SocialPost]
    var tint: Color
    var onOpen: (SocialPost) -> Void
    var onReachEnd: (() -> Void)? = nil
    @Environment(AppEnvironment.self) private var app
    @Environment(\.modulaHeroScope) private var heroScope
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @AppStorage(ModulaGridSize.storageKey) private var gridSizeRaw = ModulaGridSize.standard.rawValue
    @State private var width: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

    /// Even grid: square tiles, one gutter size both ways, columns from the real width.
    private var columnCount: Int {
        ModulaGrid.mediaColumns(width: width, size: ModulaGridSize(rawValue: gridSizeRaw) ?? .standard,
                                accessibilitySize: dynamicTypeSize.isAccessibilitySize)
    }

    var body: some View {
        LazyVGrid(columns: ModulaGrid.columns(columnCount, spacing: ModulaSpacing.mediaGutter), spacing: ModulaSpacing.mediaGutter) {
            ForEach(posts) { post in
                Button {
                    // Grid → post: the detail zooms out of this tile (RouteView consumes the arm;
                    // no-op with Reduce Motion (the profile side sheet injects its own namespace).
                    ModulaHeroMorph.arm(ModulaHeroMorph.sourceID(scope: heroScope, kind: "post", key: post.id), for: .post(post.id, .root))
                    onOpen(post)
                } label: {
                    ProfilePostTile(post: post, tint: tint)
                        .modulaHeroSource("post", key: post.id)
                        // Leading: the tile's own video / multi-photo badge sits top-trailing, and the
                        // two used to draw on top of each other.
                        .overlay(alignment: .topLeading) {
                            if post.isPinned {
                                Image(systemName: "pin.fill")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.white)
                                    .padding(5)
                                    .background(.black.opacity(0.45), in: Circle())
                                    .padding(5)
                                    .accessibilityLabel("Pinned")
                            }
                        }
                }
                .buttonStyle(ModulaPressStyle(scale: 0.95))
                // Long-press peek: large preview + quick actions without leaving the grid.
                .contextMenu {
                    Button("Open post", systemImage: "arrow.up.forward.square") { onOpen(post) }
                    Button("Copy link", systemImage: "link") {
                        PostSharing.copyLink(post, app: app)
                    }
                } preview: {
                    ProfilePostPeek(post: post, tint: tint)
                        .environment(app)
                }
                .modulaScrollReveal()
                .onAppear {
                    if post.id == posts.last?.id { onReachEnd?() }
                }
                .accessibilityIdentifier("profile.grid.\(post.id)")
            }
        }
        // Column changes (Large ↔ Standard ↔ Compact) reflow with a snappy morph
        // instead of snapping; static under Reduce Motion.
        .animation(ModulaEffectGate.reduceMotion(systemReduceMotion) ? nil : .snappy, value: columnCount)
        .modulaMeasureWidth($width)
        .clipShape(RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous))
    }
}

struct ProfilePostTile: View {
    let post: SocialPost
    var tint: Color
    @Environment(\.colorScheme) private var scheme

    private var media: SocialPostMedia? { post.primaryMedia }
    private var mediaURL: URL? { media.flatMap { $0.thumbnailURL ?? $0.previewURL ?? (isVisual($0) ? $0.url : nil) } }
    private var isVideo: Bool { media?.kind.lowercased().contains("video") == true }

    var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let mediaURL {
                    ModulaRemoteImage(url: mediaURL, cacheKey: "tile:\(mediaURL.path)", maximumPixelSize: 420) { phase in
                        switch phase {
                        case .success(let image):
                            Image(uiImage: image).resizable().scaledToFill()
                        case .loading:
                            Rectangle().fill(Color.primary.opacity(0.06)).modulaShimmer()
                        case .failure:
                            textTile
                        }
                    }
                } else {
                    textTile
                }
            }
            .clipped()
            // scaledToFill overflows the tile; without this the overflow still took taps meant
            // for the neighbouring tile.
            .contentShape(Rectangle())
            .overlay(alignment: .topTrailing) {
                if isVideo || post.media.count > 1 {
                    Image(systemName: isVideo ? "play.fill" : "square.on.square")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.4), radius: 3)
                        .padding(7)
                }
            }
            .overlay(alignment: .bottomLeading) {
                if post.likeCount > 0 {
                    Label("\(post.likeCount)", systemImage: post.liked ? "heart.fill" : "heart")
                        .font(.caption2.weight(.semibold))
                        .labelStyle(.titleAndIcon)
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(.black.opacity(0.32), in: Capsule())
                        .padding(6)
                }
            }
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(accessibilityText)
            .accessibilityAddTraits(.isButton)
    }

    private var textTile: some View {
        ZStack(alignment: .topLeading) {
            LinearGradient(
                colors: [tint.opacity(scheme == .dark ? 0.42 : 0.28), tint.modulaAdjusted(hue: 0.1).opacity(scheme == .dark ? 0.16 : 0.1)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
                if let module = post.module {
                    Label(module.name ?? "Module", systemImage: "shippingbox.fill")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(tint)
                        .lineLimit(1)
                }
                Text(post.text?.isEmpty == false ? post.text! : (post.link?.title ?? "Post"))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(5)
                    .multilineTextAlignment(.leading)
            }
            .padding(9)
        }
        .modulaScrollSpecular(strength: 0.7)
    }

    private func isVisual(_ media: SocialPostMedia) -> Bool {
        let kind = media.kind.lowercased()
        return kind.contains("image") || kind.contains("photo") || kind.contains("gif")
    }

    private var accessibilityText: String {
        var parts: [String] = []
        if isVideo { parts.append("Video post") } else if media != nil { parts.append("Photo post") } else { parts.append("Post") }
        if let text = post.text, !text.isEmpty { parts.append(ModulaRichText.plainText(text)) }
        if post.likeCount > 0 { parts.append(String(localized: "\(post.likeCount) likes")) }  // plural variant in Localizable.xcstrings
        return parts.joined(separator: ", ")
    }
}

/// Shimmering placeholder grid shown while real posts load.
struct ProfilePostGridSkeleton: View {
    var rows: Int = 2
    @AppStorage(ModulaGridSize.storageKey) private var gridSizeRaw = ModulaGridSize.standard.rawValue
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var width: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

    var body: some View {
        // Same column maths as the real grid, so nothing jumps when posts arrive.
        let count = ModulaGrid.mediaColumns(width: width, size: ModulaGridSize(rawValue: gridSizeRaw) ?? .standard,
                                            accessibilitySize: dynamicTypeSize.isAccessibilitySize)
        LazyVGrid(columns: ModulaGrid.columns(count, spacing: ModulaSpacing.mediaGutter), spacing: ModulaSpacing.mediaGutter) {
            ForEach(0..<(rows * count), id: \.self) { _ in
                Rectangle()
                    .fill(Color.primary.opacity(0.07))
                    .aspectRatio(1, contentMode: .fit)
            }
        }
        .animation(ModulaEffectGate.reduceMotion(systemReduceMotion) ? nil : .snappy, value: count)
        .modulaMeasureWidth($width)
        .clipShape(RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous))
        .modulaShimmer()
        .accessibilityLabel("Loading posts")
        .accessibilityIdentifier("profile.posts.loading")
    }
}


/// Context-menu peek for a profile grid tile (sharper image + caption + likes).
struct ProfilePostPeek: View {
    let post: SocialPost
    var tint: Color

    private var mediaURL: URL? {
        guard let media = post.primaryMedia else { return nil }
        return media.previewURL ?? media.thumbnailURL ?? media.url
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                ProfilePostTile(post: post, tint: tint)
                if let mediaURL {
                    ModulaRemoteImage(url: mediaURL, cacheKey: "peek:\(mediaURL.path)", maximumPixelSize: 1_100) { phase in
                        if case .success(let image) = phase {
                            Image(uiImage: image).resizable().scaledToFill()
                                .transition(.opacity)
                        }
                    }
                }
            }
            .frame(width: 320, height: 320)
            .clipped()
            if let text = post.text, !text.isEmpty {
                Text(ModulaRichText.attributed(text, revealSpoilers: false))
                    .font(.subheadline)
                    .lineLimit(3)
                    .padding(.horizontal, 14)
                    .padding(.top, 10)
            }
            Label("\(post.likeCount)", systemImage: post.liked ? "heart.fill" : "heart")
                .font(.caption.weight(.semibold))
                .foregroundStyle(post.liked ? Color.pink : Color.secondary)
                .padding(14)
        }
        .frame(width: 320)
        .background(Color(uiColor: .systemBackground))
    }
}


/// Pinned posts (server-flagged) lead the profile's posts, in their original order.
enum ProfilePinnedOrdering {
    static func pinnedFirst(_ posts: [SocialPost]) -> [SocialPost] {
        guard posts.contains(where: \.isPinned) else { return posts }
        return posts.filter(\.isPinned) + posts.filter { !$0.isPinned }
    }
}

// MARK: - Custom profile tabs (DESIGN §10.4)
//
// The strip is rendered from the server DTO's `tabs` when the server sends
// them, falling back to the canonical five built-ins when the field is
// absent (older server). Visitor rendering is read-only and entirely
// server-driven: hidden tabs never arrive for non-owners, and nothing here
// invents tabs for another user's profile.

extension ModulaProfile {
    /// The canonical five built-ins, as DTOs, in canonical order.
    static var canonicalTabs: [ProfileTabDto] {
        let builtins: [(key: String, title: String, icon: String)] = [
            ("posts", "Posts", "square.grid.2x2"),
            ("media", "Media", "photo"),
            ("video", "Reels", "play.rectangle"),
            ("modules", "Modules", "square.grid.3x3"),
            ("saved", "Saved", "bookmark"),
        ]
        return builtins.enumerated().map { index, builtin in
            ProfileTabDto(
                id: "builtin-\(builtin.key)", kind: "builtin", builtinKey: builtin.key,
                title: builtin.title, icon: builtin.icon, target: ProfileTabTarget(),
                position: index, hidden: false, version: 1, createdAt: nil, updatedAt: nil
            )
        }
    }

    /// The tab set to render: the server's ordered set when present,
    /// otherwise the canonical five.
    var resolvedTabs: [ProfileTabDto] {
        guard let tabs, !tabs.isEmpty else { return Self.canonicalTabs }
        return tabs.sorted { $0.position != $1.position ? $0.position < $1.position : $0.id < $1.id }
    }
}

/// One selectable strip entry: a built-in shelf or a custom tab.
enum ProfileStripSelection: Hashable, Identifiable {
    case builtin(String)
    case custom(String)

    var id: String {
        switch self {
        case .builtin(let key): return "builtin:\(key)"
        case .custom(let id): return "custom:\(id)"
        }
    }

    static func selection(for tab: ProfileTabDto) -> ProfileStripSelection {
        tab.isBuiltin ? .builtin(tab.builtinKey ?? "posts") : .custom(tab.id)
    }
}

extension ProfileTabDto {
    /// The name the identity row actually shows. Built-ins are named
    /// by the shelf they open (the server's "video" built-in is the
    /// Reels shelf), never by a DTO title the row ignores, so the
    /// editor and the row can never disagree. Custom tabs keep the
    /// owner's own title.
    var identityDisplayTitle: String {
        guard isBuiltin else { return title }
        switch builtinKey {
        case "posts": return "Posts"
        case "media": return "Media"
        case "video": return "Reels"
        case "modules": return "Modules"
        case "saved": return "Saved"
        case "pictures": return "Pictures"
        default: return title
        }
    }

    /// What a custom tab points at, in words, when the target names
    /// itself. Used only to tell two same-named tabs apart.
    var identityTargetName: String? {
        let name = target.collectionName ?? target.feedTitle
        guard let name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return nil }
        return name
    }
}

/// Content for a custom tab. Collection and feed tabs render the real
/// content surfaces; module tabs render through the existing module
/// runtime host; link tabs open externally with an external affordance.
struct ProfileCustomTabContent: View {
    let tab: ProfileTabDto
    @Environment(\.openURL) private var openURL

    var body: some View {
        switch tab.kind {
        case "collection":
            if let collectionId = tab.target.collectionId {
                CollectionDetailView(collectionID: collectionId, embedded: true)
            } else {
                unresolvedState
            }
        case "feed":
            if let feedId = tab.target.feedId {
                FeedDetailView(feedID: feedId)
            } else {
                unresolvedState
            }
        case "module":
            if let moduleId = tab.target.moduleId {
                ModuleHost(moduleID: moduleId)
            } else {
                unresolvedState
            }
        case "link":
            VStack(spacing: 14) {
                Image(systemName: "arrow.up.forward.square")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                Text(tab.title).font(.headline)
                if let raw = tab.target.url, let url = URL(string: raw) {
                    Text(raw).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    Button("Open Link") { openURL(url) }
                        .buttonStyle(.modulaPrimary)
                } else {
                    Text("This link tab has no valid URL.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 32)
            .accessibilityIdentifier("profile.tab.link.\(tab.id)")
        default:
            unresolvedState
        }
    }

    private var unresolvedState: some View {
        ModulaEmptyState(
            title: "Not linked",
            message: "This tab isn't linked to any content yet. The owner can pick a target in the tab editor.",
            symbol: "link.badge.plus"
        )
        .padding(.vertical, 8)
    }
}

/// Owner tab editor (DESIGN §10.4): create (type picker), rename, drag
/// reorder, hide/show, delete. Built-ins are hide-only, never deletable.
/// Chrome follows the Settings design system for its form-like surfaces.
struct ProfileTabsEditorView: View {
    /// People shelves the row carries beside the server tab set
    /// (Followers, Following, Connections, Links where real).
    /// No built-in governs them, so they are shown, not edited:
    /// the editor must still account for every word in the row.
    var peopleTitles: [String] = []
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var editMode: EditMode = .active
    @State private var showsCreate = false
    @State private var renameTarget: ProfileTabDto?
    @State private var renameText = ""

    private var store: ProfileTabStore { app.profileTabs }

    var body: some View {
        NavigationStack {
            List {
                if let error = store.lastError {
                    Section {
                        Text(error).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                Section {
                    ForEach(store.tabs) { tab in
                        row(tab)
                    }
                    .onMove { source, destination in
                        var ids = store.tabs.map(\.id)
                        ids.move(fromOffsets: source, toOffset: destination)
                        Task { await store.reorder(to: ids) }
                    }
                } header: {
                    Text("Tabs")
                } footer: {
                    Text("Drag to reorder. Built-in tabs can be hidden but not deleted. A tab flagged Not linked stays hidden until you pick one of your own collections, feeds or modules as its target — it never shows someone else's content.")
                }
                if !peopleTitles.isEmpty {
                    Section {
                        ForEach(peopleTitles, id: \.self) { title in
                            HStack(spacing: 12) {
                                Image(systemName: "person.2")
                                    .foregroundStyle(.secondary)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(title).lineLimit(1)
                                    Text("Always shown")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                            .accessibilityIdentifier("profile.tabs.editor.people.\(title)")
                        }
                    } header: {
                        Text("People")
                    } footer: {
                        Text("These shelves follow your identity itself, so they are not reordered or hidden here.")
                    }
                }
                Section {
                    Button {
                        showsCreate = true
                    } label: {
                        Label("New custom tab", systemImage: "plus.circle")
                            .frame(minHeight: ModulaLayout.minimumTouch)
                    }
                    .accessibilityIdentifier("profile.tabs.editor.new")
                }
            }
            .contentMargins(.bottom, 24, for: .scrollContent)
            .environment(\.editMode, $editMode)
            .navigationTitle("Identity tabs")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task { await store.load() }
            .sheet(isPresented: $showsCreate) {
                ProfileTabCreateView()
            }
            .alert("Rename Tab", isPresented: Binding(
                get: { renameTarget != nil }, set: { if !$0 { renameTarget = nil } }
            )) {
                TextField("Tab title", text: $renameText)
                Button("Save") {
                    guard let target = renameTarget else { return }
                    let title = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !title.isEmpty { Task { await store.rename(target, title: title) } }
                    renameTarget = nil
                }
                Button("Cancel", role: .cancel) { renameTarget = nil }
            }
        }
    }

    private func row(_ tab: ProfileTabDto) -> some View {
        HStack(spacing: 12) {
            Image(systemName: ModulaSystemSymbol.validated(tab.icon, fallback: "rectangle.stack"))
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(tab.identityDisplayTitle).lineLimit(1)
                Text(subtitle(tab))
                    .font(.caption)
                    .foregroundStyle(tab.target.isUnresolved ? Color.orange : Color.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Menu {
                // Built-ins are hide-only: the row names them by their
                // shelf, so a rename here would change nothing on show.
                if !tab.isBuiltin {
                    Button("Rename", systemImage: "pencil") {
                        renameText = tab.title
                        renameTarget = tab
                    }
                }
                Button(tab.hidden ? "Show Tab" : "Hide Tab", systemImage: tab.hidden ? "eye" : "eye.slash") {
                    Task { await store.setHidden(tab, hidden: !tab.hidden) }
                }
                if !tab.isBuiltin {
                    Divider()
                    Button("Delete Tab", systemImage: "trash", role: .destructive) {
                        Task { await store.delete(tab) }
                    }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Actions for \(tab.identityDisplayTitle)")
        }
        .opacity(tab.hidden ? 0.55 : 1)
        .accessibilityIdentifier("profile.tabs.editor.\(tab.id)")
    }

    private func subtitle(_ tab: ProfileTabDto) -> String {
        if tab.target.isUnresolved { return "Not linked — pick a target" }
        switch tab.kind {
        case "builtin": return tab.hidden ? "Built-in · Hidden" : "Built-in"
        case "collection": return "Collection · \(tab.target.collectionName ?? "")"
        case "feed": return "Feed · \(tab.target.feedTitle ?? "")"
        case "module": return "Module · \(tab.target.moduleId ?? "")"
        case "link": return "Link · \(tab.target.url ?? "")"
        default: return tab.kind.capitalized
        }
    }
}

/// Create flow: a type picker over the four real contracts (DESIGN §10.1).
/// The module type lists installed modules; whether a module declares a
/// `profileTab` contribution is known only to the server (no client-side
/// contribution registry exists), so the server validates at create time
/// and its rejection is shown verbatim here — never a fake success.
struct ProfileTabCreateView: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var kind = "collection"
    @State private var title = ""
    @State private var collectionId: String?
    @State private var feedId: String?
    @State private var moduleId: String?
    @State private var linkURL = ""
    @State private var errorText: String?

    private var store: ProfileTabStore { app.profileTabs }

    var body: some View {
        NavigationStack {
            SettingsScrollCanvas {
                SettingsHeroBanner(title: "New Tab", subtitle: "A custom tab on your identity, backed by one of your own collections, feeds, modules or a link.", symbol: "rectangle.stack.badge.plus")
                SettingsGroup(title: "Type") {
                    ModulaSegmentedControl("Type", selection: $kind, segments: [
                        ("collection", "Collection"),
                        ("feed", "Feed"),
                        ("module", "Module"),
                        ("link", "Link"),
                    ])
                    .padding(.vertical, 6)
                }
                SettingsGroup(title: "Title") {
                    TextField("Tab title", text: $title)
                        .font(.body)
                        .padding(.vertical, 6)
                }
                targetGroup
                if let errorText {
                    SettingsGroup(title: "Couldn't create the tab") {
                        Text(errorText).font(.subheadline).foregroundStyle(.secondary).padding(.vertical, 6)
                    }
                }
                SettingsGroup(title: "") {
                    SettingsTileRow(title: "Create Tab", symbol: "plus.circle.fill", showsChevron: false) {
                        Task { await create() }
                    }
                    .disabled(!canCreate)
                    .opacity(canCreate ? 1 : 0.45)
                }
            }
            .navigationTitle("New Tab")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .task {
                await app.collections.refresh()
                await app.feeds.loadMyFeedsIfNeeded()
            }
        }
    }

    @ViewBuilder
    private var targetGroup: some View {
        switch kind {
        case "collection":
            SettingsGroup(title: "Collection") {
                if app.collections.collections.isEmpty {
                    Text("You don't have any collections yet. Save something to a collection first, then create the tab.")
                        .font(.subheadline).foregroundStyle(.secondary).padding(.vertical, 6)
                }
                ForEach(app.collections.collections) { collection in
                    SettingsTileRow(title: collection.name, symbol: "folder", showsChevron: false) {
                        collectionId = collection.id
                        if title.isEmpty { title = collection.name }
                    }
                    if collection.id != app.collections.collections.last?.id { SettingsDivider() }
                }
            }
        case "feed":
            SettingsGroup(title: "Feed") {
                let custom = app.feeds.myFeeds.filter(\.isCustom)
                if custom.isEmpty {
                    Text("You don't have any custom feeds yet. Create one in Feeds first, then add it here.")
                        .font(.subheadline).foregroundStyle(.secondary).padding(.vertical, 6)
                }
                ForEach(custom) { feed in
                    SettingsTileRow(title: feed.title, symbol: "newspaper", showsChevron: false) {
                        feedId = feed.id
                        if title.isEmpty { title = feed.title }
                    }
                    if feed.id != custom.last?.id { SettingsDivider() }
                }
            }
        case "module":
            SettingsGroup(title: "Module", subtitle: "Only modules that declare an identity surface can host a tab; the server checks the declaration when the tab is created and will say so if a module doesn't qualify.") {
                let installed = app.catalogue.products.filter { app.catalogue.installedIDs.contains($0.id) }
                if installed.isEmpty {
                    Text("No modules are installed yet. Install one from Product Hub first.")
                        .font(.subheadline).foregroundStyle(.secondary).padding(.vertical, 6)
                }
                ForEach(installed) { product in
                    SettingsTileRow(title: product.name, symbol: "shippingbox", showsChevron: false) {
                        moduleId = product.id
                        if title.isEmpty { title = product.name }
                    }
                    if product.id != installed.last?.id { SettingsDivider() }
                }
            }
        default:
            SettingsGroup(title: "Link") {
                TextField("https://example.com", text: $linkURL)
                    .font(.body)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .padding(.vertical, 6)
            }
        }
    }

    private var canCreate: Bool {
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        switch kind {
        case "collection": return collectionId != nil
        case "feed": return feedId != nil
        case "module": return moduleId != nil
        case "link":
            let url = URL(string: linkURL.trimmingCharacters(in: .whitespacesAndNewlines))
            return url?.scheme == "http" || url?.scheme == "https"
        default: return false
        }
    }

    private func create() async {
        let target: ProfileTabTarget
        switch kind {
        case "collection":
            guard let collectionId,
                  let own = app.collections.collections.first(where: { $0.id == collectionId }) else { return }
            target = ProfileTabTarget(collectionId: own.id, collectionName: own.name)
        case "feed":
            guard let feedId,
                  let own = app.feeds.myFeeds.first(where: { $0.id == feedId }) else { return }
            target = ProfileTabTarget(feedId: own.id, feedTitle: own.title)
        case "module":
            guard let moduleId else { return }
            target = ProfileTabTarget(moduleId: moduleId)
        default:
            target = ProfileTabTarget(url: linkURL.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        if await store.create(kind: kind, title: title.trimmingCharacters(in: .whitespacesAndNewlines), icon: nil, target: target) != nil {
            dismiss()
        } else {
            errorText = store.lastError ?? "The server couldn't create that tab."
        }
    }
}

// MARK: - Identity shelf views (finds 399 and 400)
//
// One shelf slot, several honest views. The server query names the
// view and the sort (see the identity posts route); this client also
// checks every returned post against the view, so an older server
// that ignores the parameters can never dress an unfiltered page up
// as Photos. There is no Highlights view, because no curation or
// pinned-post producer exists, and no livestreams view, because live
// streams are not posts. Sort is named for what it does: recent, or
// most liked. No opaque popularity score, and a pinned post never
// jumps a most-liked order.

enum IdentityPostView: String, CaseIterable, Identifiable, Hashable, Sendable {
    case all, text, media, photos, videos
    var id: String { rawValue }

    /// The tab's name while this view is showing: the dropdown renames
    /// the tab, so the bar always says what is under it.
    var tabTitle: String {
        switch self {
        case .all: "Posts"
        case .text: "Text"
        case .media: "Media"
        case .photos: "Photos"
        case .videos: "Videos"
        }
    }

    var menuTitle: String {
        switch self {
        case .all: "All posts"
        case .text: "Text posts"
        case .media: "All media"
        case .photos: "Photos"
        case .videos: "Videos"
        }
    }

    var symbol: String {
        switch self {
        case .all: "square.grid.2x2"
        case .text: "text.alignleft"
        case .media: "photo.on.rectangle"
        case .photos: "photo"
        case .videos: "play.rectangle"
        }
    }

    /// The shareable route section carrying this filter.
    var section: ProfileSection {
        switch self {
        case .all: .posts
        case .text: .textPosts
        case .media: .media
        case .photos: .photos
        case .videos: .videos
        }
    }

    func matches(_ post: SocialPost) -> Bool {
        switch self {
        case .all: true
        case .text: post.kind == .text || post.kind == .longPost
        case .media: post.hasMedia
        case .photos: post.media.contains(where: \.isImage)
        case .videos: ProfilePostFilter.isVideo(post)
        }
    }
}

enum IdentityPostSort: String, CaseIterable, Identifiable, Hashable, Sendable {
    case recent
    case mostLiked = "most-liked"
    var id: String { rawValue }
    var title: String { self == .recent ? "Recent first" : "Most liked" }
    var symbol: String { self == .recent ? "clock" : "heart" }
}

struct IdentityPostQuery: Equatable, Hashable, Sendable {
    var view: IdentityPostView
    var sort: IdentityPostSort
    var key: String { "\(view.rawValue)|\(sort.rawValue)" }
    /// The standing posts page the profile already loads.
    var isStanding: Bool { view == .all && sort == .recent }

    /// Whether a returned page may be shown under this query at
    /// all. A recent view can be checked post by post on the phone,
    /// but most-liked is a claim about every post, not the loaded
    /// subset: an older server ignores the sort, answers the newest
    /// page, and re-sorting that under Most liked would be a fake.
    /// So most-liked stands only when the server echoes back the
    /// exact view and sort it applied (server #503); until that is
    /// deployed the shelf says it is not available yet.
    func isConfirmed(by page: ProfilePostPage) -> Bool {
        sort != .mostLiked
            || (page.appliedView == view.rawValue && page.appliedSort == sort.rawValue)
    }

    /// Returned posts, checked against the view and put in the named
    /// order. Recent keeps the server order with a pinned post first,
    /// as the shelf always did; most liked is likes, then time, then
    /// id -- the same keys the server cursor carries.
    func items(_ posts: [SocialPost]) -> [SocialPost] {
        var seen: Set<SocialPostID> = []
        let matching = posts.filter { seen.insert($0.id).inserted && view.matches($0) }
        switch sort {
        case .recent:
            return ProfilePinnedOrdering.pinnedFirst(matching)
        case .mostLiked:
            return matching.sorted {
                if $0.likeCount != $1.likeCount { return $0.likeCount > $1.likeCount }
                if $0.createdAt != $1.createdAt { return $0.createdAt > $1.createdAt }
                return $0.id > $1.id
            }
        }
    }
}

/// What this viewer chose on this identity: a posts view, a media
/// view and one named sort. Remembered per account and per identity,
/// so a video choice never hides another identity's photos and no
/// choice crosses accounts.
struct IdentityShelfChoice: Equatable, Sendable {
    var posts: IdentityPostView = .all
    var media: IdentityPostView = .media
    var sort: IdentityPostSort = .recent

    var encoded: String { "\(posts.rawValue)|\(media.rawValue)|\(sort.rawValue)" }

    init() {}

    init(encoded: String?) {
        let parts = (encoded ?? "").split(separator: "|").map(String.init)
        if parts.count == 3 {
            if let view = IdentityPostView(rawValue: parts[0]), view == .all || view == .text { posts = view }
            if let view = IdentityPostView(rawValue: parts[1]), [.media, .photos, .videos].contains(view) { media = view }
            sort = IdentityPostSort(rawValue: parts[2]) ?? .recent
        }
    }

    func query(for shelf: ProfileShelfTab) -> IdentityPostQuery? {
        switch shelf {
        case .posts: IdentityPostQuery(view: posts, sort: sort)
        case .media: IdentityPostQuery(view: media, sort: sort)
        case .reels: IdentityPostQuery(view: .videos, sort: .recent)
        default: nil
        }
    }

    /// A routed filter wins for this opening and becomes the choice.
    mutating func apply(section: ProfileSection) {
        switch section {
        case .textPosts: posts = .text
        case .media: media = .media
        case .photos: media = .photos
        case .videos: media = .videos
        default: break
        }
    }
}

enum IdentityShelfChoiceStore {
    static func key(account: String?, handle: String) -> String {
        "identity.shelf-choice.v1.\((account ?? "signed-out").lowercased()).\(handle.lowercased())"
    }

    static func load(account: String?, handle: String,
                     defaults: UserDefaults = .standard) -> IdentityShelfChoice {
        IdentityShelfChoice(encoded: defaults.string(forKey: key(account: account, handle: handle)))
    }

    static func save(_ choice: IdentityShelfChoice, account: String?, handle: String,
                     defaults: UserDefaults = .standard) {
        defaults.set(choice.encoded, forKey: key(account: account, handle: handle))
    }
}

/// Which tabs carry a dropdown of their own, and the real views in
/// it (Andrei, 2026-12-16: "I'm not seeing any dropdown on the
/// profile like on X" -- the choices existed, but only inside the
/// trailing View entry, so the tab itself said nothing). Posts and
/// Media alone, because they alone have views the identity posts
/// route can answer: all or text posts, and all media, photos or
/// videos. No Highlights (no curation producer; a pinned post is
/// already first in Recent and in the pinned rail), no Replies
/// (identity posts carry no parent field), and Reels keeps its own
/// tab rather than becoming a second name for Videos. Pure, so the
/// chevron can never appear over a shelf with nothing behind it.
enum IdentityTabDropdownPolicy {
    static func views(for shelf: ProfileShelfTab) -> [IdentityPostView] {
        switch shelf {
        case .posts: [.all, .text]
        case .media: [.media, .photos, .videos]
        default: []
        }
    }

    /// The named sort in that same dropdown. Both shelves with
    /// views apply the one shared sort in their query
    /// (IdentityShelfChoice.query), so both chevrons must offer
    /// it: Most liked picked on Posts also orders Media, and
    /// until the server confirms that order Media is honestly
    /// unavailable, so the Media dropdown itself has to carry
    /// the way back to Recent first. No views, no sort.
    static func sorts(for shelf: ProfileShelfTab) -> [IdentityPostSort] {
        views(for: shelf).isEmpty ? [] : IdentityPostSort.allCases
    }
}

/// The anchored View dropdown a shelf offers, as plain data. Every
/// option is named in words; a symbol beside it is decoration, never
/// the only truth.
struct IdentityShelfMenu {
    struct Option: Identifiable {
        let id: String
        let title: String
        let symbol: String
        let selected: Bool
        /// A standing identifier where the option already had one
        /// (the layout and grid-size rows); nil keeps the shelf-view
        /// identifier the dropdown always used.
        var identifier: String? = nil
        let action: () -> Void
    }
    struct Section: Identifiable {
        let id: String
        let title: String?
        let options: [Option]
    }
    let sections: [Section]
    /// The standing sort, in words, for VoiceOver on the chevron
    /// that offers it; nil where the menu carries no sort.
    var accessibilityValue: String? = nil
}

/// The posts layout one viewer chose for one tab of one identity.
/// Remembered per account, per identity and per tab, so circles on
/// one identity never rearrange another, and no choice crosses
/// accounts (the prefix is in the account purge). A slot nobody has
/// chosen yet reads the old device-wide layout once as its starting
/// point; choosing writes the scoped slot alone, never the global.
enum IdentityTabLayoutStore {
    static let legacyKey = "profile.postLayout"

    static func key(account: String?, handle: String, tab: ProfileShelfTab) -> String {
        "identity.tab-layout.v1.\((account ?? "signed-out").lowercased()).\(handle.lowercased()).\(tab.rawValue)"
    }

    static func load(account: String?, handle: String, tab: ProfileShelfTab,
                     defaults: UserDefaults = .standard) -> ProfilePostLayout {
        if let scoped = defaults.string(forKey: key(account: account, handle: handle, tab: tab)),
           let layout = ProfilePostLayout(rawValue: scoped) {
            return layout
        }
        // The legacy device-wide choice may start an unchosen slot
        // in grid or list, never in circles: a circles experiment
        // on one identity used to become every identity's opening
        // canvas (2026-12-15 video). Circles stand only where this
        // tab itself was explicitly chosen, above.
        let legacy = defaults.string(forKey: legacyKey)
            .flatMap(ProfilePostLayout.init(rawValue:))
        return legacy == .list ? .list : .grid
    }

    static func save(_ layout: ProfilePostLayout, account: String?, handle: String,
                     tab: ProfileShelfTab, defaults: UserDefaults = .standard) {
        defaults.set(layout.rawValue, forKey: key(account: account, handle: handle, tab: tab))
    }
}

/// One selection in the identity text row: a built-in shelf or one
/// real custom tab from the server DTO. A single value, so the row
/// can never show a shelf and a custom tab selected at once.
enum IdentityTextTabSelection: Hashable {
    case shelf(ProfileShelfTab)
    case custom(String)
}

/// One named tab in the row, as plain data.
struct IdentityTextTabEntry: Identifiable, Equatable {
    let selection: IdentityTextTabSelection
    let title: String
    /// A link tab, marked with a small arrow and named as a link
    /// for VoiceOver; its content still opens in place first.
    let isLink: Bool

    var id: String {
        switch selection {
        case .shelf(let shelf): "shelf:\(shelf.rawValue)"
        case .custom(let custom): "custom:\(custom)"
        }
    }

    var accessibilityIdentifier: String {
        switch selection {
        case .shelf(let shelf): "profile.tab.\(shelf.rawValue)"
        case .custom(let custom): "profile.tab.custom.\(custom)"
        }
    }
}

/// The row's order and selection, pure so they are testable without
/// a screen. The shelves stand first, exactly as the shelf policy
/// sent them, then the identity's real custom tabs in their DTO
/// order. That is the honest order the client holds: the shelf set
/// adds people shelves no built-in governs and drops shelves with
/// nothing real under them, so interleaving by DTO position would
/// pretend a single order the server never sent. Nothing is
/// hardcoded, no count is invented, and a repeated id can never
/// draw twice.
enum IdentityTextTabs {
    static func entries(shelves: [ProfileShelfTab],
                        shelfTitle: (ProfileShelfTab) -> String,
                        customs: [ProfileTabDto]) -> [IdentityTextTabEntry] {
        var seen: Set<String> = []
        let shelfEntries = shelves.map {
            IdentityTextTabEntry(selection: .shelf($0), title: shelfTitle($0), isLink: false)
        }
        // A custom tab is a different destination from a shelf of
        // the same name (the filmed second "Saved" is the owner's
        // Hello collection), so nothing is dropped or deleted:
        // a colliding custom carries its target's name beside its
        // own title. Collisions are counted over the whole row,
        // shelves and customs alike.
        var nameCounts: [String: Int] = [:]
        for name in shelfEntries.map(\.title) + customs.map(\.title) {
            nameCounts[name.lowercased(), default: 0] += 1
        }
        let customEntries = customs.map { tab in
            var title = tab.title
            if nameCounts[title.lowercased(), default: 0] > 1,
               let target = tab.identityTargetName,
               target.caseInsensitiveCompare(title) != .orderedSame {
                title = "\(title) · \(target)"
            }
            return IdentityTextTabEntry(selection: .custom(tab.id), title: title,
                                        isLink: tab.kind == "link")
        }
        return (shelfEntries + customEntries).filter { seen.insert($0.id).inserted }
    }

    /// Exactly one tab on show: the custom tab while one that still
    /// exists is open, else the shelf while it stands in the bar.
    /// The owner's own hidden built-in, opened transiently by its
    /// count, is the one honest none: it never rejoins the bar the
    /// owner chose, and its content says it is hidden.
    static func selected(shelf: ProfileShelfTab, shelves: [ProfileShelfTab],
                         customID: String?, customs: [ProfileTabDto]) -> IdentityTextTabSelection? {
        if let customID, customs.contains(where: { $0.id == customID }) {
            return .custom(customID)
        }
        return shelves.contains(shelf) ? .shelf(shelf) : nil
    }
}

/// Identity tabs as one quiet row of words (Andrei, 2026-12-15: the
/// icon capsule, the layout segmented control and the chip row under
/// them were three controls saying one thing). Every tab always
/// carries its real name -- the chosen view may have renamed a shelf
/// -- the selected word is bold over a static accent underline, and
/// the row scrolls in its own slot when the words need the room.
/// No capsule, pill, glass, icon or count; no travelling indicator
/// (that component has its own home, and this row needs none). The
/// one mark a word may carry is a chevron, and only where the tab
/// has a real dropdown behind it (Posts and Media, 2026-12-16):
/// it stands whether or not the tab is selected, because a choice
/// nobody can see is a choice nobody makes, and choosing from it
/// lands on that tab in the chosen view.
/// Words stay at least 44 points wide in a 48-point row that grows
/// with Dynamic Type, and the chevron -- a separate control beside
/// its word -- keeps at least that same 44 by 48 target with no
/// background of its own. VoiceOver hears the name and the
/// selection, the order follows the layout direction, and Reduce Motion lands the
/// change at once. Tabs switch by tap alone: horizontal gestures
/// over the content belong to post carousels.
struct IdentityShelfTabBar: View {
    let entries: [IdentityTextTabEntry]
    let selected: IdentityTextTabSelection?
    let accent: Color
    let onSelect: (IdentityTextTabSelection) -> Void
    /// The dropdown one shelf offers, nil where it has none. Asked
    /// per entry, so a custom tab can never borrow a shelf's views.
    var dropdown: (ProfileShelfTab) -> IdentityShelfMenu? = { _ in nil }

    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency
    @Environment(\.colorSchemeContrast) private var systemContrast
    @Environment(\.modulaContrastTransparency) private var inAppContrastTransparency
    @Environment(\.layoutDirection) private var layoutDirection
    @AppStorage(ModulaEffectsIntensity.storageKey) private var intensityRaw = ModulaEffectsIntensity.fallback.rawValue
    /// Which edges still hide tabs, from the scroll geometry alone.
    /// Booleans only, so the state changes when an edge starts or
    /// stops hiding tabs, never per scroll frame.
    @State private var fade = ModulaRailFade()

    private var reduce: Bool { ModulaEffectGate.reduceMotion(systemReduceMotion) }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 18) {
                    ForEach(entries) { entry in
                        button(entry).id(entry.id)
                    }
                }
            }
            .modulaHorizontalRail()
            .onScrollGeometryChange(for: ModulaRailFade.self) { geometry in
                ModulaScrollEdgeFadeMetrics.hidden(
                    contentOffsetX: geometry.contentOffset.x,
                    containerWidth: geometry.containerSize.width,
                    contentWidth: geometry.contentSize.width,
                    insetLeading: geometry.contentInsets.leading,
                    insetTrailing: geometry.contentInsets.trailing)
            } action: { _, value in
                if value != fade { fade = value }
            }
            // A title with more tabs beyond it fades out inside this
            // row's own slot, before the View and Edit words beside
            // it; it is never clipped mid-word against them and
            // never runs under them, because the scroll view keeps
            // its own frame in the row. An edge hiding nothing is
            // never faded, so the first and last tab stand whole at
            // rest, and the selected tab is scrolled to the centre
            // below, clear of both bands. A mask, not a canvas
            // wash: the pinned copy rests on the progressive blur,
            // where a painted band would smear solid colour over it
            // in every theme.
            .mask { edgeMask }
            .onChange(of: selected) { _, value in
                scrollSelected(value, proxy: proxy, animated: true)
            }
            // A fresh copy of this row (the floating pinned copy, or
            // first opening) starts at the leading edge, so without
            // this the selected tab stood scrolled off and the row
            // showed no selection at all (2026-12-15 video).
            .onAppear { scrollSelected(selected, proxy: proxy, animated: false) }
            .onChange(of: entries.map(\.id)) { _, _ in
                scrollSelected(selected, proxy: proxy, animated: false)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Identity tabs")
    }

    /// The shared edge-fade gates, answered exactly as the shared
    /// scroll-edge-fade modifier answers them. Contrast and
    /// transparency resolve through ModulaGlassAccessibility, so
    /// modula's own Appearance choice counts beside the system
    /// settings, not the system settings alone. This is a text
    /// row, so it is plainer than a media rail: resolved opaque
    /// or increased contrast keeps the plain clipped row at full
    /// strength rather than the rail's solid fade, and tab titles
    /// are never attenuated. Everything else is the shared
    /// treatment itself, never a copy of its rules: Reduce Motion
    /// is plain scroll, and a non-animated effects budget --
    /// Effects Off or Low Power -- removes the cue.
    private var edgeTreatment: ModulaScrollEdgeFadeMetrics.Treatment {
        let accessibility = ModulaGlassAccessibility.resolve(
            systemReduceTransparency: systemReduceTransparency,
            systemContrast: systemContrast, inApp: inAppContrastTransparency)
        if accessibility.opaque || accessibility.increasedContrast {
            return .plain
        }
        return ModulaScrollEdgeFadeMetrics.treatment(
            reduceMotion: reduce, reduceTransparency: accessibility.opaque,
            budget: ModulaEffectsBudget.resolve(intensity: .stored(intensityRaw),
                                                reduceMotion: reduce,
                                                lowPower: ModulaPowerMonitor.shared.lowPower))
    }

    /// The fade itself, only where the treatment above allows one
    /// (so the band animation below can never run under Reduce
    /// Motion, Effects Off or Low Power). The gradient points
    /// come from the shared metrics, because an HStack flips in
    /// right-to-left and a LinearGradient does not.
    @ViewBuilder
    private var edgeMask: some View {
        if edgeTreatment == .plain {
            Color.black
        } else {
            HStack(spacing: 0) {
                fadeBand(.leading, shown: fade.leading)
                Color.black
                fadeBand(.trailing, shown: fade.trailing)
            }
            .animation(.easeOut(duration: 0.18), value: fade)
        }
    }

    private func fadeBand(_ edge: ModulaScrollEdgeFadeMetrics.Edge,
                          shown: Bool) -> some View {
        let points = ModulaScrollEdgeFadeMetrics.gradientPoints(
            edge: edge, layoutDirection: layoutDirection)
        return LinearGradient(colors: [.clear, .black],
                              startPoint: points.start, endPoint: points.end)
            .frame(width: shown ? ModulaRailFade.width : 0)
    }

    private func scrollSelected(_ value: IdentityTextTabSelection?,
                                proxy: ScrollViewProxy, animated: Bool) {
        guard let value, let entry = entries.first(where: { $0.selection == value })
        else { return }
        withAnimation(animated && !reduce ? .snappy(duration: 0.3) : nil) {
            proxy.scrollTo(entry.id, anchor: .center)
        }
    }

    private func button(_ entry: IdentityTextTabEntry) -> some View {
        let isSelected = entry.selection == selected
        // The shelf behind this word, where it is one and it has a
        // dropdown; a custom tab never gets a chevron.
        let shelfMenu: (shelf: ProfileShelfTab, menu: IdentityShelfMenu)? = {
            guard case .shelf(let shelf) = entry.selection,
                  let menu = dropdown(shelf) else { return nil }
            return (shelf, menu)
        }()
        return HStack(spacing: 0) {
            Button {
                if !isSelected { onSelect(entry.selection) }
            } label: {
                HStack(spacing: 3) {
                    Text(entry.title)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                    if entry.isLink {
                        Text("↗")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                }
                .font(.subheadline.weight(isSelected ? .bold : .medium))
                .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                .frame(minWidth: ModulaLayout.minimumTouch, minHeight: 48)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(entry.isLink ? "\(entry.title), link" : entry.title)
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            .accessibilityIdentifier(entry.accessibilityIdentifier)

            if let shelfMenu {
                // The tab's own dropdown, anchored to its chevron
                // by the system, so it opens beside the word that
                // owns it and scrolls itself at any text size. The
                // standing choice carries the checkmark; a Toggle
                // in a menu is how the system draws one, and its
                // setter runs even for the choice already standing,
                // so picking it from an unselected tab still lands
                // on that tab.
                Menu {
                    ForEach(shelfMenu.menu.sections) { section in
                        Section {
                            ForEach(section.options) { option in
                                Toggle(isOn: Binding(
                                    get: { option.selected },
                                    set: { _ in option.action() })) {
                                    Label(option.title, systemImage: option.symbol)
                                }
                                .accessibilityIdentifier(
                                    option.identifier
                                        ?? "profile.tab.\(shelfMenu.shelf.rawValue).dropdown.\(option.id)")
                            }
                        } header: {
                            if let heading = section.title { Text(heading) }
                        }
                    }
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                        // The glyph stays small; the target does
                        // not. This Menu is its own control, so it
                        // needs the full minimum width itself --
                        // plain, no capsule or button background.
                        .frame(minWidth: ModulaLayout.minimumTouch, minHeight: 48)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("\(entry.title) options")
                .accessibilityValue(shelfMenu.menu.accessibilityValue ?? "")
                .accessibilityHint("Choose what this tab shows")
                .accessibilityIdentifier("profile.tab.\(shelfMenu.shelf.rawValue).dropdown")
            }
        }
        .overlay(alignment: .bottom) {
            if isSelected {
                // Full-strength accent, thick enough to read at a
                // glance over the blur; the 2.5 pt tint vanished.
                // Under the word and its chevron together: they are
                // one tab.
                Capsule()
                    .fill(accent)
                    .frame(height: 3.5)
                    .accessibilityHidden(true)
                    .allowsHitTesting(false)
            }
        }
    }
}

/// View and Edit as plain words on the page (Andrei, 2026-12-16:
/// "Don't use view and edit as buttons", superseding the glass
/// capsules of the day before, which stood huge and grey beside
/// the text tabs and clipped the last title). No capsule, card,
/// background, fill, border, rim, shadow or glass in the normal
/// appearance: semibold primary text, the same size as the tabs,
/// legible on the page and on the pinned copy's progressive blur
/// in light, dark and OLED alike because it paints nothing of its
/// own. The word stays small; the target does not -- at least the
/// minimum touch width and the tabs' own 48-point row height,
/// growing with Dynamic Type. Show Borders underlines the word,
/// the one button shape a text action can honestly wear.
struct IdentityShelfTextActionLabel: View {
    let title: String
    var showsChevron = false

    @Environment(\.accessibilityShowButtonShapes) private var showButtonShapes

    var body: some View {
        HStack(spacing: 3) {
            Text(title)
                .underline(showButtonShapes)
                .foregroundStyle(.primary)
            if showsChevron {
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
        }
        .font(.subheadline.weight(.semibold))
        .lineLimit(1)
        .fixedSize(horizontal: true, vertical: false)
        .padding(.horizontal, 6)
        .frame(minWidth: ModulaLayout.minimumTouch, minHeight: 48)
        .contentShape(Rectangle())
    }
}

/// The one trailing View entry: a plain word that opens the shelf's
/// real options -- what to show, the named sort, the layout and
/// grid size where they apply, and the address of the view -- each
/// named, the standing choice checked. It replaces the chevron
/// inside the selected tab and the icon segmented control beside
/// it, and it stands only where a shelf has options to honour.
struct IdentityShelfViewButton: View {
    let menu: IdentityShelfMenu
    /// What is on show now, in words, for VoiceOver.
    let value: String

    @State private var open = false

    var body: some View {
        Button {
            open.toggle()
        } label: {
            // A plain word with its chevron, never a capsule
            // (Andrei, 2026-12-16). No shader or filter wraps it,
            // so nothing UIKit-backed sits in a filtered layer.
            IdentityShelfTextActionLabel(title: "View", showsChevron: true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("View")
        .accessibilityValue(value)
        .accessibilityHint("Shows view, sort and layout options for this tab")
        .accessibilityIdentifier("profile.shelf.view")
        // A detent sheet, not the old compact popover (Andrei,
        // 2026-12-15: "I cannot even scroll inside the actual
        // dropdown"). The popover carried a fixed 520 pt frame;
        // opened low on the page the system clipped it to the
        // room under its anchor, its own scroll view never got
        // the drag, and the page moved behind a truncated menu.
        // The sheet always fits with safe margins, `contentScrolls`
        // makes the rows scroll inside it rather than resizing it,
        // the page behind cannot move while it is open, and an
        // outside tap, a swipe down or a choice closes it.
        .sheet(isPresented: $open) {
            ModulaSheet(sizing: .form, title: "View", contentScrolls: true) {
                dropdown
            }
            .modulaSheetStyle()
        }
    }

    /// Every option, in the sheet's own scroll view: no fixed
    /// height to clip, whatever the text size or screen.
    private var dropdown: some View {
        ScrollView {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(menu.sections) { section in
                if let heading = section.title {
                    Text(heading)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, ModulaSpacing.md)
                        .padding(.top, ModulaSpacing.sm)
                        .padding(.bottom, 2)
                        .accessibilityAddTraits(.isHeader)
                }
                ForEach(section.options) { option in
                    Button {
                        open = false
                        option.action()
                    } label: {
                        HStack(spacing: ModulaSpacing.sm) {
                            Image(systemName: option.symbol)
                                .font(.subheadline.weight(.semibold))
                                .frame(width: 22)
                                .accessibilityHidden(true)
                            Text(option.title)
                                .font(.subheadline.weight(option.selected ? .semibold : .regular))
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: ModulaSpacing.sm)
                            if option.selected {
                                Image(systemName: "checkmark")
                                    .font(.subheadline.weight(.semibold))
                                    .accessibilityHidden(true)
                            }
                        }
                        .foregroundStyle(.primary)
                        .padding(.horizontal, ModulaSpacing.md)
                        .frame(minHeight: ModulaLayout.minimumTouch)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(option.title)
                    .accessibilityAddTraits(option.selected ? [.isButton, .isSelected] : .isButton)
                    .accessibilityIdentifier(option.identifier ?? "profile.shelf.view.\(option.id)")
                }
            }
        }
        .padding(.vertical, 6)
        .padding(.bottom, 24)
        .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentMargins(.bottom, 12, for: .scrollContent)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("profile.shelf.dropdown")
    }
}

// MARK: - Find 444: the circle media canvas, optional and real

/// Pure layout for the circle canvas: a deterministic offset-row packing
/// of equal circles (size encodes nothing — no post is made to look more
/// important than another), a hard cap so the canvas never holds an
/// unbounded number of live images, and offset clamping so a drag can
/// explore everything but lose nothing.
enum CircleMediaCanvasLayout {
    /// Live circles at most; the grid stays the complete, paging surface.
    static let cap = 48
    static let diameter: CGFloat = 104
    static let gap: CGFloat = 14

    private static var step: CGFloat { diameter + gap }
    /// Offset rows sit a little closer than a square grid, like packed coins.
    private static var rowStep: CGFloat { step * 0.88 }

    static func shown(count: Int) -> Int { min(max(count, 0), cap) }

    static func columns(count: Int) -> Int {
        let n = shown(count: count)
        guard n > 0 else { return 0 }
        return min(7, max(3, Int(ceil(sqrt(Double(n))))))
    }

    /// Centre of each shown circle, in content coordinates, in order.
    static func centres(count: Int) -> [CGPoint] {
        let n = shown(count: count)
        let cols = columns(count: count)
        guard n > 0, cols > 0 else { return [] }
        return (0..<n).map { index in
            let row = index / cols
            let column = index % cols
            let offset: CGFloat = row.isMultiple(of: 2) ? 0 : step / 2
            return CGPoint(x: diameter / 2 + offset + CGFloat(column) * step,
                           y: diameter / 2 + CGFloat(row) * rowStep)
        }
    }

    static func contentSize(count: Int) -> CGSize {
        let points = centres(count: count)
        guard !points.isEmpty else { return .zero }
        return CGSize(width: (points.map(\.x).max() ?? 0) + diameter / 2,
                      height: (points.map(\.y).max() ?? 0) + diameter / 2)
    }

    /// A drag offset kept honest: content larger than the viewport stops
    /// at its own edges, content smaller stays centred instead of
    /// wandering off.
    static func clampedOffset(_ proposed: CGSize, content: CGSize, viewport: CGSize) -> CGSize {
        func axis(_ value: CGFloat, _ content: CGFloat, _ viewport: CGFloat) -> CGFloat {
            guard content > viewport else { return (viewport - content) / 2 }
            return min(0, max(viewport - content, value))
        }
        return CGSize(width: axis(proposed.width, content.width, viewport.width),
                      height: axis(proposed.height, content.height, viewport.height))
    }

    /// Centred on the packing, clamped like any drag — the still
    /// preview's only offset, and Explore's start and Reset.
    static func centredOffset(content: CGSize, viewport: CGSize) -> CGSize {
        clampedOffset(CGSize(width: (viewport.width - content.width) / 2,
                             height: (viewport.height - content.height) / 2),
                      content: content, viewport: viewport)
    }
}

/// An identity's real media posts as circles. Inline this is a still,
/// centred preview with no drag gesture of its own — it sits inside the
/// identity page's main scroll view, so a vertical drag starting on it
/// must scroll the page, exactly like a drag starting on the grid. The
/// free drag lives only in the dedicated Explore presentation, where
/// there is no page scroll to steal. A tap on a circle opens that post
/// in both places. Strictly an optional third layout beside the grid
/// and the list, which stay equal and complete — this canvas shows at
/// most `CircleMediaCanvasLayout.cap` visual media posts and says so
/// when it is holding fewer than the identity has loaded. Only posts
/// the identity page already loaded (and was allowed to load) appear;
/// nothing is fetched, invented or reordered here.
struct ProfileCircleMediaCanvas: View {
    let posts: [SocialPost]
    var tint: Color
    var onOpen: (SocialPost) -> Void

    @State private var exploring = false
    /// A post tapped inside Explore, opened once the cover has actually
    /// dismissed so navigation never happens underneath it.
    @State private var pendingPost: SocialPost?

    private var mediaPosts: [SocialPost] { posts.filter(Self.hasVisualMedia) }

    /// The same visual test the grid tile makes: a thumbnail or preview,
    /// or an image-like original. Audio and files keep the grid and list.
    private static func hasVisualMedia(_ post: SocialPost) -> Bool {
        guard let media = post.primaryMedia else { return false }
        if media.thumbnailURL != nil || media.previewURL != nil { return true }
        let kind = media.kind.lowercased()
        return kind.contains("image") || kind.contains("photo") || kind.contains("gif")
    }

    var body: some View {
        let media = mediaPosts
        if media.isEmpty {
            ModulaEmptyState(
                title: "No media to explore",
                message: "Circles show this identity's photo and video posts. The grid and list show every post.",
                symbol: "circles.hexagongrid"
            )
            .padding(.vertical, 8)
            .accessibilityIdentifier("profile.circles.empty")
        } else {
            let shown = Array(media.prefix(CircleMediaCanvasLayout.cap))
            VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                preview(shown)
                HStack(spacing: ModulaSpacing.sm) {
                    Text(caption(total: media.count, exploring: false))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button("Explore") { exploring = true }
                        .font(.footnote.weight(.semibold))
                        .frame(minHeight: ModulaLayout.minimumTouch)
                        .accessibilityIdentifier("profile.circles.explore")
                }
            }
            .accessibilityIdentifier("profile.circles")
            .fullScreenCover(isPresented: $exploring, onDismiss: {
                if let post = pendingPost {
                    pendingPost = nil
                    onOpen(post)
                }
            }) {
                ProfileCircleMediaExplore(
                    shown: shown,
                    caption: caption(total: media.count, exploring: true),
                    tint: tint
                ) { post in
                    pendingPost = post
                    exploring = false
                }
            }
        }
    }

    private func caption(total: Int, exploring: Bool) -> String {
        let shown = CircleMediaCanvasLayout.shown(count: total)
        let action = exploring
            ? "Drag to explore, tap a circle to open."
            : "Tap a circle to open, or Explore to drag around the canvas."
        if shown < total {
            return "\(action) Showing the first \(shown) of \(total) media posts loaded — the grid shows them all."
        }
        return action
    }

    /// The inline preview: centred by arithmetic on every render, with
    /// no stored offset to go stale and deliberately no gesture — the
    /// page's own scroll owns every drag that starts here, and the
    /// circles themselves are plain buttons like grid tiles.
    private func preview(_ shown: [SocialPost]) -> some View {
        // As tall as the packing on show, capped: six circles used
        // to float in a fixed 400 pt black void (2026-12-15 video).
        let needed = CircleMediaCanvasLayout.contentSize(count: shown.count).height + 24
        return GeometryReader { geo in
            let content = CircleMediaCanvasLayout.contentSize(count: shown.count)
            CircleMediaCircles(
                shown: shown, tint: tint,
                offset: CircleMediaCanvasLayout.centredOffset(content: content, viewport: geo.size),
                onOpen: onOpen
            )
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .frame(height: min(400, max(150, needed)))
        .clipShape(RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous))
    }
}

/// The circles themselves, shared by the still preview and Explore so
/// the two can never pack or label a post differently.
private struct CircleMediaCircles: View {
    let shown: [SocialPost]
    var tint: Color
    var offset: CGSize
    var onOpen: (SocialPost) -> Void

    var body: some View {
        let centres = CircleMediaCanvasLayout.centres(count: shown.count)
        ZStack(alignment: .topLeading) {
            Color.primary.opacity(0.04)
            ForEach(Array(shown.enumerated()), id: \.element.id) { index, post in
                let centre = centres[index]
                Button {
                    onOpen(post)
                } label: {
                    ProfilePostTile(post: post, tint: tint)
                        .frame(width: CircleMediaCanvasLayout.diameter,
                               height: CircleMediaCanvasLayout.diameter)
                        .clipShape(Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(ModulaPressStyle(scale: 0.95))
                .position(x: centre.x + offset.width, y: centre.y + offset.height)
                .accessibilityIdentifier("profile.circles.\(post.id)")
            }
        }
    }
}

/// The dedicated canvas: full screen, no scroll view around it, so the
/// drag can own the surface without taking anything from the page.
/// Done and Reset view keep the drag from being the only way to
/// understand or leave the surface.
private struct ProfileCircleMediaExplore: View {
    let shown: [SocialPost]
    let caption: String
    var tint: Color
    var onOpen: (SocialPost) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var offset: CGSize = .zero
    @State private var dragStart: CGSize?
    @State private var placed = false

    var body: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            HStack(spacing: ModulaSpacing.sm) {
                Text("Circles")
                    .font(.headline)
                Spacer(minLength: 0)
                Button("Reset view") { placed = false }
                    .font(.footnote.weight(.semibold))
                    .frame(minHeight: ModulaLayout.minimumTouch)
                    .disabled(shown.isEmpty)
                    .accessibilityIdentifier("profile.circles.reset")
                Button("Done") { dismiss() }
                    .font(.footnote.weight(.semibold))
                    .frame(minHeight: ModulaLayout.minimumTouch)
                    .accessibilityIdentifier("profile.circles.done")
            }
            if shown.isEmpty {
                ModulaEmptyState(
                    title: "No media to explore",
                    message: "Circles show this identity's photo and video posts. The grid and list show every post.",
                    symbol: "circles.hexagongrid"
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .accessibilityIdentifier("profile.circles.explore.empty")
            } else {
                canvas
                Text(caption)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(ModulaLayout.contentInset)
        .accessibilityIdentifier("profile.circles.explore.canvas")
    }

    private var canvas: some View {
        GeometryReader { geo in
            let content = CircleMediaCanvasLayout.contentSize(count: shown.count)
            CircleMediaCircles(shown: shown, tint: tint, offset: offset, onOpen: onOpen)
                .frame(width: geo.size.width, height: geo.size.height)
                .clipped()
                // A real drag (past a tap's wobble) pans; a tap still
                // opens. High priority is safe here and only here: this
                // presentation has no scroll view to hand the drag to.
                .highPriorityGesture(
                    DragGesture(minimumDistance: 12)
                        .onChanged { value in
                            if dragStart == nil { dragStart = offset }
                            let start = dragStart ?? .zero
                            offset = CircleMediaCanvasLayout.clampedOffset(
                                CGSize(width: start.width + value.translation.width,
                                       height: start.height + value.translation.height),
                                content: content, viewport: geo.size)
                        }
                        .onEnded { _ in dragStart = nil }
                )
                .onAppear { place(content: content, viewport: geo.size) }
                .onChange(of: placed) { _, isPlaced in
                    if !isPlaced { place(content: content, viewport: geo.size) }
                }
                .onChange(of: geo.size) { _, size in
                    offset = CircleMediaCanvasLayout.clampedOffset(offset, content: content, viewport: size)
                }
                // The media can shrink, grow or be replaced under a
                // dragged offset (a refresh while Explore is open):
                // reclamp against the new packing at once, so a stale
                // offset can never leave an empty or unreachable canvas.
                .onChange(of: shown.map(\.id)) { _, ids in
                    dragStart = nil
                    offset = CircleMediaCanvasLayout.clampedOffset(
                        offset,
                        content: CircleMediaCanvasLayout.contentSize(count: ids.count),
                        viewport: geo.size)
                }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous))
    }

    /// Start (and Reset) centred on the packing, clamped like any drag.
    private func place(content: CGSize, viewport: CGSize) {
        let target = CircleMediaCanvasLayout.centredOffset(content: content, viewport: viewport)
        withAnimation(ModulaEffectGate.reduceMotion(reduceMotion) ? nil : .snappy) { offset = target }
        placed = true
    }
}
