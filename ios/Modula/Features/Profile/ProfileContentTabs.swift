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
    var id: String { rawValue }
    var symbol: String { self == .grid ? "square.grid.3x3" : "list.bullet.below.rectangle" }
    var title: String { self == .grid ? "Grid" : "List" }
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
                        UIPasteboard.general.url = ModulaShareLink.post(post.id)
                        HapticEngine.shared.play(.success)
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
