import SwiftUI
import AVFoundation
import UIKit

struct DiscoverDashboardView: View {
    let dashboard: DiscoverDashboard
    let previewPosts: [DiscoverPost]
    let featuredProducts: [CatalogueProduct]
    let installedIDs: Set<String>
    var followBusyID: String?
    var onTopic: (DiscoverTopic) -> Void
    var onPerson: (DiscoverPerson) -> Void
    var onFollow: (DiscoverPerson) -> Void
    var onSeePeople: () -> Void
    var onPost: (DiscoverPost) -> Void
    var onModule: (CatalogueProduct) -> Void
    var onSeeModules: () -> Void
    var onReel: ((Reel) -> Void)? = nil

    private var shelfPeople: [DiscoverPerson] {
        Array(dashboard.people.sorted { $0.usefulness > $1.usefulness }.prefix(10))
    }

    private var heroItems: [DiscoverHeroItem] {
        var items: [DiscoverHeroItem] = []
        for t in dashboard.topics.prefix(4) { items.append(.topic(t)) }
        for p in previewPosts.prefix(3) where p.media?.url != nil { items.append(.post(p)) }
        for m in featuredProducts.prefix(2) { items.append(.module(m)) }
        return Array(items.prefix(6))
    }

    /// Mixed media for the mosaic: muted reels (video) interleaved with image posts.
    private var mosaicTiles: [DiscoverMosaicTile] {
        var videos = dashboard.reels.filter { $0.media?.url != nil }.prefix(4).map(DiscoverMosaicTile.reel)
        var images = (previewPosts + dashboard.posts)
            .filter { $0.media?.url != nil }
            .reduce(into: [DiscoverPost]()) { acc, post in if !acc.contains(where: { $0.id == post.id }) { acc.append(post) } }
            .prefix(10)
            .map(DiscoverMosaicTile.post)
        var out: [DiscoverMosaicTile] = []
        while out.count < 12, !(videos.isEmpty && images.isEmpty) {
            // Video lands on the big slot of every other row.
            if out.count % 3 == 0, !videos.isEmpty { out.append(videos.removeFirst()) }
            else if !images.isEmpty { out.append(images.removeFirst()) }
            else { out.append(videos.removeFirst()) }
        }
        return out
    }

    var body: some View {
        // Round 27 speed: the people sort and the mosaic de-dupe ran twice per render; build once.
        let people = shelfPeople
        let tiles = mosaicTiles
        let jumpSections = DiscoverDashboardSection.available(
            topics: !dashboard.topics.isEmpty,
            people: !people.isEmpty,
            reels: !dashboard.reels.isEmpty && onReel != nil,
            mosaic: tiles.count >= 3,
            modules: !featuredProducts.isEmpty,
            posts: !previewPosts.isEmpty
        )
        ScrollViewReader { proxy in
        LazyVStack(alignment: .leading, spacing: 28) {
            DiscoverHeroCarousel(items: [.welcome] + heroItems, onTopic: onTopic, onPost: onPost, onModule: onModule, onExplore: onSeeModules)
                .modulaPageEntrance()
            // No Feeds card here any more: feeds live on Home's segments,
            // not routed through Discover.
            // Round 27: jump straight to a shelf.
            DiscoverJumpBar(sections: jumpSections, proxy: proxy)
            if !dashboard.topics.isEmpty {
                DiscoverTopicRail(topics: Array(dashboard.topics.prefix(8)), onOpen: onTopic)
                    .id(DiscoverDashboardSection.topics.scrollID)
            }
            if !people.isEmpty {
                DiscoverPeopleShelf(people: people, followBusyID: followBusyID, onSeeAll: onSeePeople, onOpen: onPerson, onFollow: onFollow)
                    .id(DiscoverDashboardSection.people.scrollID)
            }
            if !dashboard.reels.isEmpty, let onReel {
                DiscoverReelsShelf(reels: dashboard.reels, onOpen: onReel)
                    .id(DiscoverDashboardSection.reels.scrollID)
            }
            if tiles.count >= 3 {
                DiscoverMosaic(
                    tiles: tiles,
                    topics: Array(dashboard.topics.prefix(8)),
                    onPost: onPost,
                    onReel: { reel in onReel?(reel) },
                    onTopic: onTopic
                )
                .id(DiscoverDashboardSection.mosaic.scrollID)
            }
            if !featuredProducts.isEmpty {
                DiscoverFeaturedModulesRail(products: Array(featuredProducts.prefix(8)), installedIDs: installedIDs, onSeeAll: onSeeModules, onOpen: onModule)
                    .id(DiscoverDashboardSection.modules.scrollID)
            }
            if !previewPosts.isEmpty {
                DiscoverPostShelf(posts: Array(previewPosts.prefix(3)), onOpen: onPost)
                    .id(DiscoverDashboardSection.posts.scrollID)
            } else if !dashboard.media.isEmpty {
                VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                    Text("Visuals").font(.title3.bold())
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(Array(dashboard.media.prefix(6).enumerated()), id: \.offset) { item in
                                DiscoverMediaPreview(media: item.element).frame(width: 180).modulaCarouselReveal()
                            }
                        }
                        .scrollTargetLayout()
                    }
                    // Find 577: a flick lands on a card, not between two.
                    .scrollTargetBehavior(.viewAligned)
                    .modulaEdgeToEdgeRail()
                }
            }
        }
        }
    }
}

enum DiscoverHeroItem: Identifiable, Hashable {
    case welcome
    case topic(DiscoverTopic), post(DiscoverPost), module(CatalogueProduct)
    var id: String {
        switch self {
        case .welcome: "welcome"
        case .topic(let t): "topic.\(t.id)"
        case .post(let p): "post.\(p.id)"
        case .module(let m): "module.\(m.id)"
        }
    }
}

struct DiscoverHeroCarousel: View {
    let items: [DiscoverHeroItem]
    var onTopic: (DiscoverTopic) -> Void
    var onPost: (DiscoverPost) -> Void
    var onModule: (CatalogueProduct) -> Void
    var onExplore: () -> Void = {}
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var page = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TabView(selection: $page) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                    heroCard(item).tag(index).padding(.horizontal, ModulaSpacing.hairline)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(height: 220)
            .overlay(alignment: .bottomTrailing) {
                // Find 532: only the page digit moves; the total is still.
                HStack(spacing: 3) {
                    Text("\(page + 1)")
                        .contentTransition(.numericText(value: Double(page + 1)))
                    Text("/ \(items.count)")
                }
                    .animation(reduceMotion ? nil : .snappy, value: page)
                    .font(.caption2.weight(.bold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 9)
                    .frame(height: 24)
                    .modulaGlass(in: Capsule(), interactive: false)
                    .padding(14)
                    .accessibilityHidden(true)
            }
            HStack(spacing: 6) {
                ForEach(items.indices, id: \.self) { i in
                    Capsule()
                        .fill(i == page ? app.appearance.liveAccent : Color.primary.opacity(0.18))
                        .frame(width: i == page ? 18 : 6, height: 6)
                        .animation(ModulaEffectGate.reduceMotion(reduceMotion) ? nil : .snappy, value: page)
                }
            }
            .frame(maxWidth: .infinity)
            .accessibilityHidden(true)
        }
    }

    private func heroCard(_ item: DiscoverHeroItem) -> some View {
        let accent = app.appearance.liveAccent
        return Button {
            switch item {
            case .welcome: onExplore()
            case .topic(let t): onTopic(t)
            case .post(let p): onPost(p)
            case .module(let m): onModule(m)
            }
            HapticEngine.shared.play(.navigation)
        } label: {
            ZStack(alignment: .bottomLeading) {
                heroBackdrop(item)
                LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .center, endPoint: .bottom)
                VStack(alignment: .leading, spacing: 6) {
                    Text(eyebrow(item)).font(.caption2.weight(.bold)).foregroundStyle(.white.opacity(0.7))
                        .padding(.horizontal, ModulaSpacing.xs).padding(.vertical, ModulaSpacing.xxs)
                        .modulaGlass(in: Capsule(), interactive: false, tint: .white.opacity(0.12))
                    Text(title(item)).font(.title3.bold()).foregroundStyle(.white).lineLimit(2)
                    if let sub = subtitle(item) {
                        Text(sub).font(.subheadline).foregroundStyle(.white.opacity(0.8)).lineLimit(2)
                    }
                    if case .post(let post) = item { heroPostMeta(post) }
                    if case .welcome = item {
                        HStack(spacing: ModulaSpacing.xs) {
                            Text("Explore now")
                            Image(systemName: "arrow.right")
                        }
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, ModulaSpacing.md)
                        .frame(height: 40)
                        .modulaPrimaryCTA()
                        .padding(.top, 6)
                    }
                }
                .padding(18)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous)
                .stroke(LinearGradient(colors: [.white.opacity(0.28), .white.opacity(0.04)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 0.8))
            .shadow(color: accent.opacity(0.25), radius: 16, y: 8)
        }
        .buttonStyle(.modulaPressTilt)
        .accessibilityLabel(title(item))
    }

    /// Author + real engagement so a text-only post card isn't an empty black slab.
    private func heroPostMeta(_ post: DiscoverPost) -> some View {
        HStack(spacing: ModulaSpacing.xs) {
            if let author = post.author {
                ModulaAvatar(initials: author.initials, url: author.avatarURL, size: 22, name: author.displayName)
                Text(author.displayName).font(.caption.weight(.semibold)).foregroundStyle(.white).lineLimit(2)
            }
            Spacer(minLength: 4)
            if let likes = post.likeCount, likes > 0 {
                Label("\(likes)", systemImage: "heart.fill").font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.85))
            }
            if let replies = post.replyCount, replies > 0 {
                Label("\(replies)", systemImage: "bubble.left.fill").font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.85))
            }
        }
        .padding(.top, ModulaSpacing.xxs)
    }

    @ViewBuilder private func heroBackdrop(_ item: DiscoverHeroItem) -> some View {
        switch item {
        case .welcome:
            ZStack(alignment: .trailing) {
                Image("SceneMountainLake").resizable().scaledToFill()
                Image("SproutBuilder").resizable().scaledToFit().frame(width: 130).padding(.trailing, ModulaSpacing.md).offset(y: -10)
            }
        case .topic(let topic):
            DiscoverTopicArtwork(seed: topic.id)
        case .post(let post):
            if let url = post.media?.url {
                ModulaRemoteImage(url: url, cacheKey: "discover-hero:\(url.absoluteString)", maximumPixelSize: 1200) { phase in
                    switch phase {
                    case .success(let image): Image(uiImage: image).resizable().scaledToFill()
                    default: DiscoverTopicArtwork(seed: post.id)
                    }
                }
            } else {
                DiscoverTopicArtwork(seed: post.id)
            }
        case .module(let product):
            ProductBackdrop(product: product)
        }
    }

    private func eyebrow(_ item: DiscoverHeroItem) -> String {
        switch item { case .welcome: "TODAY"; case .topic: "TRENDING"; case .post: "POPULAR"; case .module: "MODULE" }
    }
    private func title(_ item: DiscoverHeroItem) -> String {
        switch item {
        case .welcome: "Welcome to Modula"
        case .topic(let t): t.label
        case .post(let p): p.text.map { String($0.prefix(80)) } ?? "Post"
        case .module(let m): m.name
        }
    }
    private func subtitle(_ item: DiscoverHeroItem) -> String? {
        switch item {
        case .welcome: "Your space. Your people. Your modules."
        case .topic(let t): t.summary ?? t.postCountLabel
        case .post(let p): p.author.map { "@\($0.handle)" }
        case .module(let m): m.description
        }
    }
}

struct DiscoverBentoTopics: View {
    let topics: [DiscoverTopic]
    var onOpen: (DiscoverTopic) -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    var body: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            ModulaSectionHeader(title: "Trending topics")
            if dynamicTypeSize.isAccessibilitySize {
                VStack(spacing: ModulaSpacing.gutter) {
                    ForEach(Array(topics.enumerated()), id: \.element.id) { item in
                        DiscoverTopicCard(topic: item.element, rank: item.offset + 1, fillsWidth: true) { onOpen(item.element) }
                    }
                }
            } else {
                // Even count only, so the 2-column grid never leaves a lone card.
                let shown = Array(topics.prefix(6))
                let grid = shown.count > 1 ? Array(shown.prefix(shown.count - shown.count % 2)) : shown
                LazyVGrid(columns: ModulaGrid.columns(2, spacing: ModulaSpacing.gutter), spacing: ModulaSpacing.gutter) {
                    ForEach(Array(grid.enumerated()), id: \.element.id) { item in
                        DiscoverTopicCard(topic: item.element, rank: item.offset + 1, fillsWidth: true) { onOpen(item.element) }
                            .frame(maxWidth: .infinity, minHeight: 100)
                    }
                }
            }
        }
    }
}

struct DiscoverModuleSpotlight: View {
    let products: [CatalogueProduct]
    let installedIDs: Set<String>
    var onSeeAll: () -> Void
    var onOpen: (CatalogueProduct) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            HStack {
                Text("Module spotlight").font(.title3.bold())
                Spacer()
                Button("See all", action: onSeeAll).font(.subheadline.weight(.semibold))
            }
            if let lead = products.first { ProductHero(product: lead) { onOpen(lead) } }
            ForEach(products.dropFirst()) { product in
                ProductCard(product: product, installed: installedIDs.contains(product.id)) { onOpen(product) }
            }
        }
    }
}


// MARK: - Mosaic

enum DiscoverMosaicTile: Identifiable, Hashable {
    case post(DiscoverPost)
    case reel(Reel)

    var id: String {
        switch self {
        case .post(let post): "post.\(post.id)"
        case .reel(let reel): "reel.\(reel.id)"
        }
    }

    var searchableText: String {
        switch self {
        case .post(let post): [post.text, post.media?.title, post.media?.altText].compactMap { $0 }.joined(separator: " ").lowercased()
        case .reel(let reel): (reel.caption ?? "").lowercased()
        }
    }
}

/// Mixed-size grid (one big tile + two small per row, alternating sides, then a row of three).
/// Video tiles autoplay muted only while mostly on screen. Tag chips filter the mosaic in place;
/// the chosen chip morphs into the header of the filtered feed.
struct DiscoverMosaic: View {
    let tiles: [DiscoverMosaicTile]
    let topics: [DiscoverTopic]
    var onPost: (DiscoverPost) -> Void
    var onReel: (Reel) -> Void
    var onTopic: (DiscoverTopic) -> Void

    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @State private var selected: DiscoverTopic?
    /// Find 653: one coordinator for the whole mosaic, at the tiles' old
    /// mostly-on-screen threshold. Before this every reel tile at 70%
    /// held its own decoder and played at once.
    @State private var videoCoordinator = FeedVideoCoordinator(activationThreshold: 0.7)
    @Namespace private var tagSpace
    private let gap: CGFloat = 6
    private let unit: CGFloat = 118

    private var calm: Bool { ModulaEffectGate.reduceMotion(systemReduceMotion) }

    private var visible: [DiscoverMosaicTile] {
        guard let selected else { return tiles }
        let key = selected.label.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        return tiles.filter { $0.searchableText.contains(key) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            header
            if !topics.isEmpty { tagRow }
            let items = visible
            if items.isEmpty, let selected {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Nothing in the mosaic for #\(selected.label) yet.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Button {
                        onTopic(selected)
                    } label: {
                        Label("Open #\(selected.label) feed", systemImage: "arrow.up.right")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14).padding(.vertical, 9)
                            .modulaGlass(in: Capsule(), interactive: true, tint: nil)
                    }
                    .buttonStyle(ModulaPressStyle(scale: 0.95, haptic: .navigation))
                }
                .transition(.opacity)
            } else {
                grid(items)
            }
        }
        .animation(calm ? .easeOut(duration: 0.15) : .spring(response: 0.45, dampingFraction: 0.82), value: selected)
        .accessibilityIdentifier("discover.mosaic")
    }

    @ViewBuilder
    private var header: some View {
        HStack(spacing: ModulaSpacing.xs) {
            if let selected {
                Button {
                    self.selected = nil
                    HapticEngine.shared.play(.selection)
                } label: {
                    HStack(spacing: 6) {
                        Text("#\(selected.label)").font(.title3.bold())
                        Image(systemName: "xmark.circle.fill").font(.subheadline).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 14).padding(.vertical, 7)
                    .modulaGlass(in: Capsule(), interactive: true, tint: nil)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Filtered by \(selected.label). Clear filter")
                Spacer()
                Button("See all") { onTopic(selected) }
                    .font(.subheadline.weight(.semibold))
            } else {
                Text("Mosaic").font(.title3.bold())
                Spacer()
            }
        }
    }

    /// Tag filter — the shared segmented control ("All" + topics; scrolls past five, auto-centres the pick).
    private var tagRow: some View {
        let selection = Binding<DiscoverTopic.ID?>(
            get: { selected?.id },
            set: { id in selected = id.flatMap { id in topics.first { $0.id == id } } }
        )
        return ModulaSegmentedControl<DiscoverTopic.ID?>(
            segments: [.init(id: nil, title: "All")] + topics.map { .init(id: $0.id, title: "#\($0.label)") },
            selection: selection, compact: true, accessibilityLabel: "Mosaic tags",
            identifier: { id in id.map { "discover.mosaic.tag.\($0)" } ?? "discover.mosaic.tag.all" }
        )
        .transition(.opacity)
    }

    @ViewBuilder
    private func grid(_ items: [DiscoverMosaicTile]) -> some View {
        let rows = stride(from: 0, to: items.count, by: 3).map { Array(items[$0..<min($0 + 3, items.count)]) }
        // Lazy rows: every tile holds an image load, and a reel tile can
        // hold a decoder — none of that should exist below the fold.
        LazyVStack(spacing: gap) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                mosaicRow(row, style: index % 3)
            }
        }
    }

    @ViewBuilder
    private func mosaicRow(_ row: [DiscoverMosaicTile], style: Int) -> some View {
        if row.count == 3 && style != 2 {
            GeometryReader { geo in
                let big = (geo.size.width - gap) * 2 / 3
                let small = geo.size.width - gap - big
                HStack(spacing: gap) {
                    if style == 1 {
                        smallColumn(Array(row.dropFirst()), width: small)
                    }
                    tile(row[0], size: CGSize(width: big, height: unit * 2 + gap))
                    if style == 0 {
                        smallColumn(Array(row.dropFirst()), width: small)
                    }
                }
            }
            .frame(height: unit * 2 + gap)
        } else {
            GeometryReader { geo in
                let count = CGFloat(max(row.count, 1))
                let w = (geo.size.width - gap * (count - 1)) / count
                HStack(spacing: gap) {
                    ForEach(row) { item in tile(item, size: CGSize(width: w, height: unit * 1.2)) }
                }
            }
            .frame(height: unit * 1.2)
        }
    }

    private func smallColumn(_ items: [DiscoverMosaicTile], width: CGFloat) -> some View {
        VStack(spacing: gap) {
            ForEach(items) { item in tile(item, size: CGSize(width: width, height: unit)) }
        }
    }

    private func tile(_ item: DiscoverMosaicTile, size: CGSize) -> some View {
        Button {
            switch item {
            case .post(let post): onPost(post)
            case .reel(let reel):
                ModulaHeroMorph.disarm()
                onReel(reel)
            }
        } label: {
            DiscoverMosaicTileView(item: item, videoCoordinator: videoCoordinator)
                .frame(width: size.width, height: size.height)
                .clipShape(RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous).stroke(.white.opacity(0.12), lineWidth: 0.6))
        }
        .buttonStyle(ModulaPressStyle(scale: 0.97, haptic: .navigation))
        .transition(calm ? .opacity : .scale(scale: 0.9).combined(with: .opacity))
    }
}

private struct DiscoverMosaicTileView: View {
    let item: DiscoverMosaicTile
    let videoCoordinator: FeedVideoCoordinator
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            switch item {
            case .post(let post):
                ModulaMediaPlaceholder(hex: post.media?.colour, symbol: "photo.fill")
                if let url = post.media?.url {
                    ModulaRemoteImage(url: url, cacheKey: "mosaic:\(post.id)", maximumPixelSize: 600) { phase in
                        if case .success(let image) = phase {
                            Image(uiImage: image).resizable().scaledToFill()
                        }
                    }
                }
            case .reel(let reel):
                ModulaMediaPlaceholder(hex: reel.posterColor)
                if let poster = reel.media?.posterURL {
                    ModulaRemoteImage(url: poster, cacheKey: "reel-poster:\(reel.id)", maximumPixelSize: 600) { phase in
                        if case .success(let image) = phase {
                            Image(uiImage: image).resizable().scaledToFill()
                        }
                    }
                }
                if let url = reel.media?.url, videoCoordinator.activeVideoID == reel.id,
                   ModulaPreferences.allowsVideoAutoplay(systemReduceMotion: reduceMotion) {
                    MosaicLoopingVideo(url: url)
                        .transition(.opacity)
                }
                Image(systemName: "play.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(6)
                    .background(.black.opacity(0.35), in: Circle())
                    .padding(ModulaSpacing.xs)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            }
        }
        .contentShape(Rectangle())
        // The feed's own quantised screen-visibility bucket, so the
        // coordinator is told only when a tile's 5% bucket changes and
        // picks the most visible reel (with its hysteresis). Post tiles
        // report nothing.
        .onGeometryChange(for: Int.self) { [viewportHeight] proxy in
            ModulaVideoSurface.visibleBucket(proxy.frame(in: .global), viewportHeight: viewportHeight)
        } action: { bucket in
            if case .reel(let reel) = item {
                videoCoordinator.updateVisibility(id: reel.id, fraction: Double(bucket) / 20)
            }
        }
        .onDisappear {
            if case .reel(let reel) = item { videoCoordinator.remove(id: reel.id) }
        }
        .accessibilityLabel(label)
    }

    private var viewportHeight: CGFloat { UIScreen.main.bounds.height }

    private var label: String {
        switch item {
        case .post(let post): post.media?.altText ?? post.text ?? "Post"
        case .reel(let reel): "Reel by \(reel.creator.displayName)"
        }
    }
}

/// Muted, looping, layer-backed player. Created only while its tile is visible and torn
/// down when it scrolls away, so at most the on-screen tiles hold a decoder.
private struct MosaicLoopingVideo: UIViewRepresentable {
    let url: URL

    func makeUIView(context: Context) -> MosaicPlayerView {
        let view = MosaicPlayerView()
        view.start(url: url)
        return view
    }

    func updateUIView(_ view: MosaicPlayerView, context: Context) {}

    static func dismantleUIView(_ view: MosaicPlayerView, coordinator: ()) {
        view.stop()
    }
}

private final class MosaicPlayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    private var looper: AVPlayerLooper?
    private var player: AVQueuePlayer?

    func start(url: URL) {
        let item = AVPlayerItem(url: url)
        let queue = AVQueuePlayer()
        queue.isMuted = true
        queue.preventsDisplaySleepDuringVideoPlayback = false
        looper = AVPlayerLooper(player: queue, templateItem: item)
        player = queue
        if let layer = layer as? AVPlayerLayer {
            layer.player = queue
            layer.videoGravity = .resizeAspectFill
        }
        isUserInteractionEnabled = false
        queue.play()
    }

    func stop() {
        player?.pause()
        looper?.disableLooping()
        looper = nil
        (layer as? AVPlayerLayer)?.player = nil
        player = nil
    }
}


// MARK: - Reference-style section header + rails

/// Finds 577 + 623: card rails settle on a card, and cards are a
/// fraction of the window they are actually in — one card plus a peek
/// on a phone, more of the rail on a wide window, wider still at
/// accessibility text sizes so words are not truncated to fit a
/// fixed width. Bounds keep a very narrow or very wide window sane.
enum DiscoverRailSizing {
    static func featuredWidth(container: CGFloat, accessibility: Bool) -> CGFloat {
        let fraction: CGFloat = accessibility ? 0.92 : 0.78
        return min(360, max(240, container * fraction))
    }
    static func topicWidth(container: CGFloat, accessibility: Bool) -> CGFloat {
        let fraction: CGFloat = accessibility ? 0.72 : 0.42
        return min(220, max(140, container * fraction))
    }
}

/// Section header with a leading accent glyph and a "See all →" trailing link (44pt target).
/// Horizontal trending-topic cards: rank, big "#" watermark, real post count, arrow affordance.
struct DiscoverTopicRail: View {
    let topics: [DiscoverTopic]
    var onOpen: (DiscoverTopic) -> Void
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    var body: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
            ModulaSectionHeader(title: "Trending topics", symbol: "flame.fill")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(Array(topics.enumerated()), id: \.element.id) { index, topic in
                        Button { onOpen(topic); HapticEngine.shared.play(.navigation) } label: {
                            ZStack(alignment: .bottomLeading) {
                                DiscoverTopicArtwork(seed: topic.id)
                                LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .top, endPoint: .bottom)
                                Text("#")
                                    .font(.system(size: 96, weight: .black, design: .rounded))
                                    .foregroundStyle(.white.opacity(0.14))
                                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                                    .offset(x: 8, y: -14)
                                VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                                    Text("#\(index + 1)").font(.caption.weight(.bold)).foregroundStyle(.white.opacity(0.85))
                                    Text(topic.label).font(.headline).foregroundStyle(.white).lineLimit(2)
                                    HStack {
                                        if let count = topic.postCountLabel {
                                            Text(count).font(.caption).foregroundStyle(.white.opacity(0.85))
                                        }
                                        Spacer(minLength: 4)
                                        Image(systemName: "arrow.right")
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(.white)
                                            .frame(width: 26, height: 26)
                                            .modulaGlass(in: Circle(), interactive: false)
                                    }
                                }
                                .padding(ModulaSpacing.sm)
                            }
                            .containerRelativeFrame(.horizontal) { length, _ in
                                DiscoverRailSizing.topicWidth(container: length, accessibility: dynamicTypeSize.isAccessibilitySize)
                            }
                            .frame(height: 120)
                            .clipShape(RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous))
                        }
                        .buttonStyle(.modulaPressTilt)
                        .accessibilityLabel([topic.label, topic.postCountLabel].compactMap { $0 }.joined(separator: ", "))
                        .modulaCarouselReveal()
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
            .modulaEdgeToEdgeRail()
            .scrollClipDisabled()
        }
    }
}

/// Two-up compact module cards with an Open / Install pill (accent), like the reference.
struct DiscoverFeaturedModulesRail: View {
    let products: [CatalogueProduct]
    let installedIDs: Set<String>
    var onSeeAll: () -> Void
    var onOpen: (CatalogueProduct) -> Void
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    var body: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
            ModulaSectionHeader(title: "Featured modules", symbol: "shippingbox.fill", action: onSeeAll)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(products) { product in
                        let installed = installedIDs.contains(product.id)
                        Button { onOpen(product); HapticEngine.shared.play(.navigation) } label: {
                            HStack(alignment: .center, spacing: 10) {
                                ProductArtwork(product: product, size: 48)
                                VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                                    Text(product.name).font(.subheadline.weight(.semibold)).lineLimit(2)
                                    Text(product.description).font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                                }
                                Spacer(minLength: 4)
                                Text(installed ? "Open" : "Get")
                                    .font(.caption.weight(.bold))
                                    .padding(.horizontal, ModulaSpacing.sm)
                                    .frame(height: 30)
                                    .modulaPrimaryCTA()
                            }
                            .padding(ModulaSpacing.sm)
                            .containerRelativeFrame(.horizontal, alignment: .leading) { length, _ in
                                DiscoverRailSizing.featuredWidth(container: length, accessibility: dynamicTypeSize.isAccessibilitySize)
                            }
                            .frame(minHeight: 76)
                            .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous), interactive: true)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(product.name), \(installed ? "installed, open" : "get")")
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
            .modulaEdgeToEdgeRail()
            .scrollClipDisabled()
        }
    }
}
