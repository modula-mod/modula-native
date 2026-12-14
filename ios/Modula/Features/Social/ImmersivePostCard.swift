import SwiftUI
import UIKit

/// Visual treatment for `PostCard`. `.immersive` is the Home feed's media-first card.
enum PostCardStyle: Sendable {
    case standard
    case immersive
}

/// The one string post translation judges and renders. The menu used
/// to decide on the raw markup while the block translated the plain
/// text, so a post whose length was all markup (a one-letter link, a
/// long spoiler) could be offered Translate and then render no
/// control at all. Judging and rendering the same plain string, with
/// hidden content already redacted by `plainText`, means a menu row
/// that exists always has a control to show.
enum PostMenuTranslationPolicy {
    static func plainText(_ text: String?) -> String? {
        guard let text, !text.isEmpty else { return nil }
        let plain = ModulaRichText.plainText(text)
        return plain.isEmpty ? nil : plain
    }

    static func isOffered(text: String?, alreadyShowing: Bool) -> Bool {
        guard !alreadyShowing, let plain = plainText(text) else { return false }
        return PostTranslationPolicy.decision(for: plain, explicitRequest: true) != nil
    }
}

// MARK: - Emoji reactions

/// One emoji in the reaction picker, mapped to the closest semantic value the backend accepts.
struct PostEmojiReaction: Identifiable, Hashable, Sendable {
    let emoji: String
    let title: String
    let reaction: SocialReaction
    var id: String { emoji }

    static let heart = PostEmojiReaction(emoji: "❤️", title: "Love", reaction: .like)

    /// Quick bar: heart, laugh, wow, sad, angry, fire (then "+").
    static let quick: [PostEmojiReaction] = [
        heart,
        .init(emoji: "😂", title: "Laugh", reaction: .laugh),
        .init(emoji: "😮", title: "Wow", reaction: .curious),
        .init(emoji: "😢", title: "Sad", reaction: .like),
        .init(emoji: "😡", title: "Angry", reaction: .like),
        .init(emoji: "🔥", title: "Fire", reaction: .fire),
    ]

    static let grid: [String] = [
        "❤️", "😂", "😮", "😢", "😡", "🔥", "😍", "🥰", "🤣", "😭",
        "🥲", "😎", "🤩", "🥳", "🎉", "👏", "🙌", "🙏", "🫶", "💯",
        "✨", "💡", "🤔", "🧐", "🤯", "😱", "😴", "🤤", "😈", "💀",
        "👀", "💪", "🌈", "⭐️", "🍿", "☕️", "🎶", "📸", "🌸", "🐐",
    ]

    /// Searchable "+" grid: emoji with names/keywords (first word is the VoiceOver name).
    static let catalog: [(String, String)] = [
        ("❤️", "heart love red like"), ("😂", "laugh joy tears funny lol"), ("😮", "wow surprised shock"),
        ("😢", "sad cry tear"), ("😡", "angry mad rage"), ("🔥", "fire hot lit flame"),
        ("😍", "love eyes heart crush"), ("🥰", "adore hearts smile love"), ("🤣", "rolling laugh lmao funny"),
        ("😭", "sob crying sad"), ("🥲", "smile tear bittersweet"), ("😎", "cool sunglasses"),
        ("🤩", "starstruck amazing wow"), ("🥳", "party celebrate birthday"), ("🎉", "tada celebrate party congrats"),
        ("👏", "clap applause bravo"), ("🙌", "raised hands praise celebrate"), ("🙏", "pray thanks please support"),
        ("🫶", "heart hands support love"), ("💯", "hundred perfect fire"), ("✨", "sparkles magic shine"),
        ("💡", "idea insightful bulb smart"), ("🤔", "thinking hmm curious"), ("🧐", "monocle curious inspect"),
        ("🤯", "mind blown wow"), ("😱", "scream shock scared"), ("😴", "sleep tired bored"),
        ("🤤", "drool yum want"), ("😈", "devil mischief"), ("💀", "skull dead lol"),
        ("👀", "eyes look curious watching"), ("💪", "strong muscle support flex"), ("🌈", "rainbow pride colour"),
        ("⭐️", "star favourite great"), ("🍿", "popcorn drama watching"), ("☕️", "coffee morning"),
        ("🎶", "music notes song"), ("📸", "camera photo picture"), ("🌸", "blossom flower spring"),
        ("🐐", "goat greatest best"), ("👍", "thumbs up like yes good"), ("👎", "thumbs down dislike no"),
        ("😆", "grin laugh happy"), ("😊", "blush smile happy"), ("😇", "angel innocent"),
        ("🤗", "hug support warm"), ("🤝", "handshake deal agree support"), ("✅", "check done yes correct"),
        ("❗️", "exclamation important"), ("❓", "question curious what"), ("🚀", "rocket launch ship fast"),
        ("🏆", "trophy win champion celebrate"), ("💎", "gem diamond valuable"), ("🧠", "brain smart insightful"),
        ("📈", "chart growth up"), ("🎯", "target bullseye insightful"), ("🫡", "salute respect"),
        ("😬", "grimace awkward yikes"), ("🙃", "upside down silly"), ("😤", "huff determined"),
        ("💔", "broken heart sad"), ("🌟", "glowing star shine"), ("🍀", "clover luck"),
    ]

    static func custom(_ emoji: String) -> PostEmojiReaction {
        if let quick = quick.first(where: { $0.emoji == emoji }) { return quick }
        let reaction: SocialReaction
        switch emoji {
        case "😍", "🥰", "😊", "😇", "💔": reaction = .love
        case "🥳", "🎉", "👏", "🙌", "🏆", "🚀", "🫡": reaction = .celebrate
        case "💡", "🧠", "🎯", "📈", "💎": reaction = .insightful
        case "🤔", "🧐", "👀", "🤯", "😱", "❓", "❗️", "😬": reaction = .curious
        case "🙏", "🫶", "💪", "🤗", "🤝": reaction = .support
        case "💯", "⭐️", "✨", "🌟", "😎", "🐐": reaction = .fire
        case "🤣", "😆", "💀", "🙃": reaction = .laugh
        default: reaction = .like
        }
        return PostEmojiReaction(emoji: emoji, title: emoji, reaction: reaction)
    }
}

/// Remembers which emoji the viewer picked per post (the server stores the semantic reaction).
@MainActor @Observable
final class PostEmojiReactionStore {
    static let shared = PostEmojiReactionStore()
    private(set) var emojis: [String: String] = [:]
    @ObservationIgnored private let key = "post.emojiReactions.v1"

    private init() {
        emojis = (UserDefaults.standard.dictionary(forKey: key) as? [String: String]) ?? [:]
    }

    func emoji(for postID: SocialPostID) -> String? { emojis[postID] }

    func set(_ emoji: String?, for postID: SocialPostID) {
        emojis[postID] = emoji
        if emojis.count > 600 {
            emojis = Dictionary(uniqueKeysWithValues: emojis.prefix(400).map { ($0.key, $0.value) })
        }
        UserDefaults.standard.set(emojis, forKey: key)
    }
}

private struct ImmersiveViewerItem: Identifiable {
    let attachment: ModulaAttachment
    let gallery: [ModulaAttachment]
    var id: String { attachment.id }
}

// MARK: - Card

/// Media-first Home card: full-bleed media in a 24pt glass card, overlaid header, caption and a
/// vertical Liquid Glass action rail; text posts get an elevated glass card in the same language.
struct ImmersivePostCard: View {
    let post: SocialPost
    var isOwnPost = false
    var onOpenPost: () -> Void
    var onOpenAuthor: () -> Void
    var onLike: () -> Void
    var onComment: () -> Void
    var onRepost: () -> Void
    var onSave: () -> Void
    var onShare: (() -> Void)? = nil
    var onContextAction: ((ModulaContextAction) -> Void)? = nil
    var onOpenMedia: (@MainActor (SocialPostMedia) -> Void)? = nil
    var onOpenModule: (@MainActor (SocialPostModule) -> Void)? = nil
    var videoCoordinator: FeedVideoCoordinator? = nil
    /// Post detail shows comments inline below, so the card drops its comment button and
    /// "Add a comment…" strip there (comment intents focus the inline composer instead).
    var showsCommentAffordances: Bool = true
    /// `.detail` is the opened post as a screen, not this card with its
    /// radius removed: a full-bleed hero or an editorial writing layout,
    /// then one story sheet carrying the identity, the writing and the
    /// action dock into the conversation. The detail bar owns the menu.
    var style: Style = .feed
    /// Status bar plus floating bar, measured by the detail screen.
    var detailTopClearance: CGFloat = 0
    /// Reports whether that bar is over the media hero right now.
    var onDetailHeroUnderChrome: ((Bool) -> Void)? = nil
    enum Style: Sendable { case feed, detail }
    private var isDetail: Bool { style == .detail }

    @Environment(AppEnvironment.self) private var app
    @Environment(\.dynamicTypeSize) private var postTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.trailingInteractionInset) private var trailingInteractionInset
    /// Global Y of the screen's top chrome bottom edge (nav bar + safe area), measured by the feed.
    @Environment(\.modulaTopChromeBottom) private var topChromeBottom
    /// True while the action rail would sit under the header's search/bell/chat cluster.
    @State private var railUnderHeader = false
    @Environment(\.openURL) private var openURL
    /// The app's real scheme. Media stages force `.dark` for legibility over photos, but the
    /// post menu must present in the app scheme so it reads like the accessory Options menu.
    @Environment(\.colorScheme) private var appScheme

    @State private var heartBurst = 0
    @State private var page: Int? = 0
    @State private var showsReactions = false
    @State private var hoveredReaction: String?
    @State private var showsReactionGrid = false
    @State private var viewer: ImmersiveViewerItem?
    /// Feed → viewer: the cover zooms out of this card's media stage (iOS 18 zoom; off with Reduce Motion).
    @Namespace private var viewerZoom
    @State private var reactionFrames: [String: CGRect] = [:]
    /// Heart frame (card space) for picker placement. A reference box, not
    /// @State: the heart geometry is reported while scrolling and must not
    /// re-render the card on every frame.
    @State private var heartFrameBox = ModulaFrameBox()
    private var heartFrame: CGRect {
        get { heartFrameBox.frame }
        nonmutating set { heartFrameBox.frame = newValue }
    }
    @State private var suppressHeartTap = false
    @State private var captionExpanded = false
    @State private var pinchScale: CGFloat = 1
    @State private var pinchBase: CGFloat = 1
    @State private var saveBounce = 0
    @State private var showsTranslation = false
    /// Finger position (card space) while the reaction picker is open — drives dock magnification.
    /// Round 62: a reference box, not @State: the finger moving no longer re-renders the card.
    @State private var fingerBox = ModulaFrameBox()
    private var fingerPoint: CGPoint? {
        get { fingerBox.frame.width == 1 ? fingerBox.frame.origin : nil }
        nonmutating set { fingerBox.frame = newValue.map { CGRect(origin: $0, size: CGSize(width: 1, height: 1)) } ?? .zero }
    }
    /// The card's frame + last tap point for the browser link morph. Separate
    /// from `fingerBox`, which the reaction picker owns.
    @State private var linkBox = ModulaFrameBox()
    @State private var barSize: CGSize = .zero
    @State private var bursts: [ReactionBurst] = []
    /// P12: the article reader for this card's post, when it carries one.
    @State private var articleReader: SocialPost? = nil
    @State private var showsDetailAltText = false

    private var radius: CGFloat { isDetail ? 0 : 24 }
    private var space: String { "immersive.\(post.id)" }
    private var calm: Bool { reduceMotion || ModulaPreferences.extraMotionReduction }

    var body: some View {
        withPostAccessibility(cardBody)
        .sheet(isPresented: $showsReactionGrid) {
            Group {
                // Shared-sheet step 5.
                ModulaSheet(sizing: .form) {
                    ReactionGridSheet { emoji in
                        showsReactionGrid = false
                        apply(.custom(emoji))
                    }
                }
            }
            .modulaSheetStyle()
            .modulaGlassPresentation()
        }
        .fullScreenCover(item: $viewer) { item in
            AttachmentViewerRouter(attachment: item.attachment, imageGallery: item.gallery, caption: post.text.map(ModulaRichText.plainText), shareGate: .post(post.id)) { viewer = nil }
                .environment(app)
                .modulaZoomDestination(id: "viewer", namespace: viewerZoom, reduceMotion: calm)
        }
        .fullScreenCover(item: $articleReader) { post in
            if let article = post.article {
                ArticleReaderView(post: post, article: article)
            }
        }
        .environment(\.modulaLinkSource, linkSource)
        .environment(\.openURL, OpenURLAction { url in
            if let route = PostTextLinks.route(for: url) {
                app.navigation.push(route)
                return .handled
            }
            return ModulaLinkRouter.handle(url, source: linkSource)
        })
    }

    /// The post card before its VoiceOver annotations: media/text content plus
    /// the overlays, gestures and the swipe-takeover observer. Extracted from
    /// `body` so the compiler type-checks it as its own expression.
    private var cardBody: some View {
        let canonical = ModulaPostMapper.map(post, galleryLimit: isDetail ? nil : 10)
        let pages = Self.mediaPages(canonical)
        return Group {
            if isDetail {
                detailCard(canonical, pages: pages)
            } else if pages.isEmpty {
                textCard(canonical)
            } else {
                mediaCard(canonical, pages: pages)
            }
        }
        .coordinateSpace(.named(space))
        .overlay { pickerLayer }
        .overlay {
            ZStack {
                ForEach(bursts) { burst in ReactionBurstView(burst: burst) }
            }
            .allowsHitTesting(false)
        }
        .zIndex(showsReactions || !bursts.isEmpty ? 5 : 0)
        // Detail starts at the physical top edge; a card gutter here
        // would put a canvas strip back above the picture.
        .padding(.vertical, isDetail ? 0 : ModulaSpacing.xxs)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { linkBox.frame = $0 }
        // Tap tracker (see PostCard): the touch point lets a link tap morph
        // out of the actual link. A UIKit simultaneous recognizer, never a
        // SwiftUI DragGesture: on iOS 26 a DragGesture on every card
        // starved the feed's scroll pan (2026-12-13 P0), and at
        // minimumDistance 8 it never even saw a real tap.
        .gesture(ModulaSimultaneousDrag(onChanged: { value in
            linkBox.tapPoint = value.location
            linkBox.tapDate = Date()
        }))
        // Gate post share/save pans while the dock or full emoji grid is up.
        .postReactionPickerPresented(showsReactions || showsReactionGrid)
        // A swipe pan took over the touch while the picker was open: the pan's
        // arena win can cancel the scrub gesture, so its onEnded close never
        // runs and the picker (and the feed scroll lock) stays latched until a
        // tap or the 10s watchdog. Close deterministically on the takeover
        // signal instead (H-S1). The picker lives here, so this one observer
        // covers the Home, Profile and Discover/Search call sites.
        .onReceive(NotificationCenter.default.publisher(for: .modulaPostSwipeTookOver)) { _ in
            if showsReactions { closePicker() }
        }
    }

    /// Post-card VoiceOver: element, label, identifier and actions. Kept in its
    /// own function so the compiler type-checks the long accessibility chain as
    /// a separate, smaller expression — a single chained expression this long in
    /// `body` exceeds the type-checker's reasonable-time budget (the swipe-sticks
    /// fix added one more modifier above this chain and CI failed to build).
    private func withPostAccessibility<V: View>(_ view: V) -> some View {
        view
            .accessibilityElement(children: .contain)
            .accessibilityLabel(post.voiceOverSummary)
            .accessibilityIdentifier("home.post.\(post.id)")
            .accessibilityAction(named: "React", onLike)
            .accessibilityAction(named: "Choose reaction") { showsReactions = true }
            .accessibilityAction(named: "Comment", onComment)
            .accessibilityAction(named: "Save", onSave)
            .accessibilityAction(named: "Share") { share() }
            .accessibilityAction(named: "Open Author", onOpenAuthor)
            .accessibilityAction(named: "Copy Link") {
                PostMenuExecutor.run("copy-link", request: menuRequest(anchor: .zero), app: app)
            }
            .accessibilityAction(named: "Who reacted") { openReactors() }
    }

    private var linkSource: ModulaBrowserSource {
        // Read at tap time by the openURL handler, so the tap point is fresh;
        // the card's real frame replaces the old `.zero` (centre fallback).
        var source = ModulaBrowserSource(post: post, onLike: onLike, onComment: onComment, onRepost: onRepost, onSave: onSave, onShare: onShare, originFrame: linkBox.frame, frameBox: linkBox)
        source.linkFrame = linkBox.linkRect()
        return source
    }

    // MARK: Media pages

    static func mediaPages(_ post: ModulaPost) -> [ModulaAttachment] {
        guard post.content.first?.isMediaFirst == true else { return [] }
        var pages: [ModulaAttachment] = []
        for block in post.content {
            switch block {
            case .image(let value): pages.append(value.attachment)
            case .video(let value): pages.append(value.attachment)
            case .imageGallery(let value): pages.append(contentsOf: value.attachments)
            default: break
            }
        }
        return Array(pages.prefix(10))
    }

    /// Adaptive geometry lives in PostMediaAspect (shared with the
    /// inline renderer): exact-aspect fill for conventional single
    /// media, whole tall/wide/unknown media, side-by-side carousel
    /// cards for several. This seam only reports what this card's
    /// overlaid chrome actually renders -- header, every caption row,
    /// comment strip, rail -- so clearance is derived from it and a
    /// tall card's own bottom caption is never under the post
    /// caption. Static and shared with Home prefetch, so prefetch
    /// plans the card that will really appear. PR #758 sequencing is
    /// NOT a smaller bottom clearance here: its detail hero has none
    /// of this chrome and needs its own detail clearance path (see
    /// PostMediaAspect's header).
    @MainActor
    static func mediaClearance(
        post: SocialPost, canonical: ModulaPost, pages: [ModulaAttachment],
        showsCommentAffordances: Bool, isDetail: Bool, typeSize: DynamicTypeSize
    ) -> PostMediaChromeClearance {
        PostMediaAspectPolicy.immersiveClearance(
            PostMediaImmersiveChrome(
                authorName: post.author?.displayName ?? "Modula",
                hasLocationSubtitle: canonical.context.location != nil,
                stackedBadgeCount: (post.author?.effectiveBadge.isVerified == true ? 1 : 0)
                    + (post.author?.badges.isEmpty == false ? 1 : 0),
                showsMoreButton: !isDetail,
                hasText: post.text?.isEmpty == false,
                hasReactionSummary: max(post.reactionCount, post.likeCount) > 0
                    && !topReactionEmojis(for: post).isEmpty,
                hasChipRow: canonical.context.audioTitle != nil
                    || canonical.context.location != nil
                    || canonical.context.module != nil,
                isCarousel: pages.count > 1,
                showsCommentStrip: showsCommentAffordances,
                hasVideo: pages.contains { $0.kind == .video }),
            typeSize: typeSize)
    }

    private func mediaClearance(_ canonical: ModulaPost, pages: [ModulaAttachment]) -> PostMediaChromeClearance {
        Self.mediaClearance(post: post, canonical: canonical, pages: pages,
                            showsCommentAffordances: showsCommentAffordances,
                            isDetail: isDetail, typeSize: postTypeSize)
    }

    private var font: Font.Design { app.appearance.fontDesign }

    // MARK: Media card

    @ViewBuilder
    private func mediaCard(_ canonical: ModulaPost, pages: [ModulaAttachment]) -> some View {
        let current = min(max(page ?? 0, 0), pages.count - 1)
        let isVideo = pages[current].kind == .video
        VStack(alignment: .leading, spacing: 10) {
            mediaStage(canonical, pages: pages, current: current, isVideo: isVideo)
            extraBlocks(canonical)
            translationBlock
        }
    }

    @ViewBuilder
    private var translationBlock: some View {
        if showsTranslation, let text = PostMenuTranslationPolicy.plainText(post.text) {
            PostTranslationControl(text: text, autoStart: true, explicitRequest: true)
                .padding(.horizontal, 10)
                .transition(.opacity.combined(with: .move(edge: .top)))
        }
    }

    private func mediaStage(_ canonical: ModulaPost, pages: [ModulaAttachment], current: Int, isVideo: Bool) -> some View {
        let expandable: ModulaAttachment? = isVideo ? pages[current] : nil
        // Rail is a ZStack sibling, not an overlay on the preview `contextMenu`.
        // Long-press on Like must open the reaction picker, never the post preview.
        return ZStack(alignment: .bottomTrailing) {
            mediaStageBase(canonical, pages: pages)
                .environment(\.colorScheme, .dark)
                .overlay(alignment: .top) { mediaHeader(canonical, pages: pages, current: current) }
                .overlay(alignment: .bottomLeading) { captionBlock(canonical, pages: pages, current: current, isVideo: isVideo) }
                .postMenuLongPress(enabled: !showsReactions && !suppressHeartTap, previewStyle: .immersive) { menuRequest(anchor: $0) }
                .environment(\.colorScheme, appScheme)
                .overlay(alignment: .bottom) {
                    if showsCommentAffordances { mediaCommentStrip(isVideo: isVideo) }
                }
            rail(expandable: expandable, gallery: pages)
                // Keep the floating rail out of the header: while its top edge is above the
                // header's bottom edge (measured, not hard-coded) it fades out and stops taking
                // touches, so it never overlaps the search/bell/chat cluster. Bool output: this
                // only updates state when the answer flips, not on every scroll frame.
                .onGeometryChange(for: Bool.self) { proxy in
                    topChromeBottom > 0 && proxy.frame(in: .global).minY < topChromeBottom + 6
                } action: { railUnderHeader = $0 }
                .opacity(railUnderHeader ? 0 : 1)
                .allowsHitTesting(!railUnderHeader)
                .animation(calm ? nil : .easeOut(duration: 0.15), value: railUnderHeader)
        }
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .overlay { if !isDetail { mediaCardStroke } }
        // Shadows are cast by a plain shape behind the (opaque) media instead of the whole
        // media/video/overlay tree: shadowing the tree forced an offscreen render pass for
        // every card on every scroll frame.
        .background {
            if !isDetail {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(Color.black)
                    .shadow(color: glow.opacity(0.28), radius: 18, y: 8)
                    .shadow(color: .black.opacity(0.12), radius: 4, y: 2)
            }
        }
        .environment(\.colorScheme, .dark)
        .modulaZoomSource(id: "viewer", namespace: viewerZoom)
    }

    @ViewBuilder
    private func mediaStageBase(_ canonical: ModulaPost, pages: [ModulaAttachment]) -> some View {
        if pages.allSatisfy(\.isMissingMedia) {
            // Every page is missing (no URL, failed, expired or rejected): a short, honest stage
            // instead of a tall empty dark slab. Header and caption overlays still sit on top.
            MediaUnavailableStage(kind: pages.first?.kind ?? .image, count: pages.count)
                .frame(maxWidth: .infinity)
                .frame(height: isDetail ? detailTopClearance + 190 : ModulaLayout.mediaUnavailableHeight)
        } else {
            mediaStageBaseLoaded(canonical, pages: pages)
        }
    }

    private func mediaStageBaseLoaded(_ canonical: ModulaPost, pages: [ModulaAttachment]) -> some View {
        PostMediaAspectContainer(
            items: pages.map(PostMediaAspectItem.init),
            context: isDetail ? .detail : .feed,
            clearance: mediaClearance(canonical, pages: pages)
        ) { plan in
            Color.black
                .overlay { mediaPager(pages, plan: plan) }
                // Scrims belong to media the chrome sits on. A preserved
                // picture or carousel has its own chrome clearance, so a
                // fade would only darken the picture it was kept off.
                .overlay(alignment: .top) { if plan.fillsFrame { mediaTopFade } }
                .overlay(alignment: .bottom) { if plan.fillsFrame { mediaBottomFade } }
                .overlay { DoubleTapHeartBurst(trigger: heartBurst) }
        }
        .frame(maxWidth: .infinity)
    }

    private var mediaTopFade: some View {
        LinearGradient(
            colors: isDetail
                ? [.black.opacity(0.46), .black.opacity(0.20), .clear]
                : [.black.opacity(0.55), .black.opacity(0.18), .clear],
            startPoint: .top, endPoint: .bottom)
            // Detail: just past the floating bar, so a short landscape
            // hero is not mostly scrim.
            .frame(height: isDetail ? detailTopClearance + 24 : 120)
            .allowsHitTesting(false)
    }

    private var mediaBottomFade: some View {
        LinearGradient(colors: [.clear, .black.opacity(0.35), .black.opacity(0.78)], startPoint: .top, endPoint: .bottom)
            .frame(height: 210)
            .allowsHitTesting(false)
    }

    private var mediaCardStroke: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .strokeBorder(
                LinearGradient(colors: [.white.opacity(0.42), .white.opacity(0.08), .white.opacity(0.2)], startPoint: .topLeading, endPoint: .bottomTrailing),
                lineWidth: 0.8
            )
            .allowsHitTesting(false)
    }

    private var glow: Color {
        if let hex = post.glowColour, let color = Color(immersiveHex: hex) { return color }
        return app.appearance.liveAccent
    }

    @ViewBuilder
    private func mediaPager(_ pages: [ModulaAttachment], plan: PostMediaAspectPlan) -> some View {
        if plan.isCarousel {
            // Side-by-side cards at one common height, each as wide as
            // its own aspect makes it, the next peeking in. The same
            // native horizontal ScrollView + rail as before (#737):
            // horizontal drags belong to the carousel, vertical
            // scrolling stays with the feed, and no SwiftUI drag
            // gesture is added anywhere near it.
            // Counter and dots count the LEADING-MOST card, by design
            // (review 6339124461): several narrow cards are visible at
            // once, so at the end the counter reads e.g. 7/9 with 9 on
            // screen, and tapping dot 9 scrolls it into view without
            // making it leading. The alternative -- a screen of empty
            // trailing room so the last card can reach the leading
            // edge -- is worse than an honest leading count.
            ScrollView(.horizontal) {
                LazyHStack(alignment: .center, spacing: PostMediaAspectPolicy.spacing) {
                    ForEach(Array(pages.enumerated()), id: \.offset) { index, attachment in
                        mediaPage(attachment, gallery: pages,
                                  size: plan.itemSizes.indices.contains(index) ? plan.itemSizes[index] : CGSize(width: plan.containerWidth, height: plan.mediaHeight),
                                  fillsFrame: false)
                            .frame(height: plan.mediaHeight)
                            .id(index)
                            .accessibilityLabel("\(attachment.accessibilityLabel), \(index + 1) of \(pages.count)")
                    }
                }
                .scrollTargetLayout()
            }
            .contentMargins(.leading, PostMediaAspectPolicy.horizontalInset, for: .scrollContent)
            // Room to scroll the last card clear of the action rail.
            .contentMargins(.trailing, PostMediaAspectPolicy.horizontalInset + plan.trailingClearance, for: .scrollContent)
            .modulaHorizontalRail()
            .scrollTargetBehavior(.viewAligned)
            .scrollIndicators(.hidden)
            .scrollPosition(id: $page)
            .onChange(of: page) { _, _ in HapticEngine.shared.play(.selection) }
            .padding(.top, plan.topClearance)
            .padding(.bottom, plan.bottomClearance)
        } else if let attachment = pages.first {
            mediaPage(attachment, gallery: pages,
                      size: plan.itemSizes.first ?? CGSize(width: plan.containerWidth, height: plan.mediaHeight),
                      fillsFrame: plan.fillsFrame)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.top, plan.topClearance)
                .padding(.bottom, plan.bottomClearance)
        }
    }

    @ViewBuilder
    private func mediaPage(_ attachment: ModulaAttachment, gallery: [ModulaAttachment], size: CGSize, fillsFrame: Bool) -> some View {
        Group {
            if attachment.isMissingMedia {
                MediaUnavailableStage(kind: attachment.kind, count: 1)
                    .frame(width: size.width, height: size.height)
            } else if attachment.resolvedRemoteState != .ready {
                ZStack {
                    Color(white: 0.12)
                    VStack(spacing: 8) {
                        ProgressView().tint(.white)
                        Text("Processing").font(.system(.caption, design: font, weight: .semibold)).foregroundStyle(.white.opacity(0.7))
                    }
                }
                .frame(width: size.width, height: size.height)
            } else if attachment.kind == .video {
                ModulaVideoSurface(
                    attachment: attachment,
                    coordinator: videoCoordinator,
                    onExpand: { viewer = ImmersiveViewerItem(attachment: attachment, gallery: gallery) },
                    height: nil,
                    cornerRadius: fillsFrame ? 0 : 16,
                    immersive: true,
                    preservesAspect: true
                )
                .frame(width: size.width, height: size.height)
            } else {
                PostMediaAspectImage(attachment: attachment, displaySize: size,
                                     fillsFrame: fillsFrame, cornerRadius: fillsFrame ? 0 : 16)
                    .scaleEffect(pinchScale)
                    .animation(calm ? nil : .interactiveSpring(response: 0.28, dampingFraction: 0.82), value: pinchScale)
                    .contentShape(Rectangle())
                    .onTapGesture { if pinchScale <= 1.05 { openMedia(attachment) } }
                    .simultaneousGesture(
                        MagnificationGesture()
                            .onChanged { value in
                                guard !calm else { return }
                                pinchScale = min(max(pinchBase * value, 1), 3.2)
                            }
                            .onEnded { _ in
                                pinchBase = 1
                                withAnimation(calm ? nil : .spring(response: 0.32, dampingFraction: 0.78)) { pinchScale = 1 }
                                HapticEngine.shared.play(.selection)
                            }
                    )
                    .accessibilityLabel(attachment.accessibilityLabel)
                    .accessibilityHint("Opens the post. Pinch to zoom.")
            }
        }
        .simultaneousGesture(TapGesture(count: 2).onEnded {
            guard ModulaPreferences.doubleTapToLike else { return }
            if !post.liked && post.viewerReaction == nil { onLike() }
            HapticEngine.shared.play(.reactionSelect) // same haptic as picking a reaction
            heartBurst += 1
        })
    }

    private func openMedia(_ attachment: ModulaAttachment) {
        if let media = post.media.first(where: { $0.id == attachment.id }) {
            onOpenMedia?(media)
        } else {
            onOpenPost()
        }
    }

    // MARK: Header

    private func mediaHeader(_ canonical: ModulaPost, pages: [ModulaAttachment], current: Int) -> some View {
        HStack(alignment: .center, spacing: 10) {
            authorButton(canonical, onMedia: true)
            Spacer(minLength: 6)
            if pages.count > 1 {
                Text("\(current + 1)/\(pages.count)")
                    .font(.system(.caption2, design: font, weight: .bold).monospacedDigit())
                    .foregroundStyle(.white)
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .modulaGlass(in: Capsule(), interactive: false)
                    .accessibilityLabel("Item \(current + 1) of \(pages.count)")
            }
            if !isDetail { moreButton(onMedia: true) }
        }
        .padding(.horizontal, 12)
        .padding(.top, 12)
    }

    private func authorButton(_ canonical: ModulaPost, onMedia: Bool) -> some View {
        Button(action: onOpenAuthor) {
            HStack(spacing: 10) {
                RingedAvatar(author: post.author, size: onMedia ? 38 : 34)
                authorMeta(canonical, onMedia: onMedia)
            }
            .foregroundStyle(onMedia ? Color.white : Color.primary)
            .shadow(color: onMedia ? .black.opacity(0.35) : .clear, radius: 3, y: 1)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(post.author.map { "\($0.displayName), @\($0.handle)" } ?? "Author")
        .accessibilityHint("Opens profile")
        .accessibilityIdentifier(post.author.map { "home.author.\($0.id)" } ?? "home.author.unknown")
    }

    @ViewBuilder
    private func authorMeta(_ canonical: ModulaPost, onMedia: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            authorNameRow(onMedia: onMedia)
            authorSubtitle(canonical, onMedia: onMedia)
        }
    }

    private func authorNameRow(onMedia: Bool) -> some View {
        // Accessibility text sizes: stack name and time so neither truncates to "…".
        let large = postTypeSize.isAccessibilitySize
        let layout = large
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 2))
            : AnyLayout(HStackLayout(spacing: 4))
        return layout {
            Text(post.author?.displayName ?? "Modula")
                .font(.system(.subheadline, design: font, weight: .semibold))
                .lineLimit(large ? 3 : 1)
            if let author = post.author, author.effectiveBadge.isVerified {
                VerificationBadgeView(badge: author.effectiveBadge, size: 13)
            }
            if let author = post.author {
                ProfileBadgeBylineIcon(badges: author.badges, size: 13)
            }
            Text("· \(ActivityRelativeTime.string(from: post.createdAt))")
                .font(.system(.caption, design: font))
                .foregroundStyle(onMedia ? Color.white.opacity(0.9) : Color.primary.opacity(0.62))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .layoutPriority(-1)
                // Pointer hover (iPad) and VoiceOver get the exact date.
                .help(ModulaPostDateText.complete(post.createdAt))
                .accessibilityLabel(ModulaPostDateText.posted(post.createdAt))
        }
    }

    @ViewBuilder
    private func authorSubtitle(_ canonical: ModulaPost, onMedia: Bool) -> some View {
        if let location = canonical.context.location {
            Label(location, systemImage: "mappin.and.ellipse")
                .font(.system(.caption2, design: font, weight: .medium))
                .foregroundStyle(onMedia ? Color.white.opacity(0.85) : Color.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .labelStyle(TightLabelStyle())
        } else if let handle = post.author?.handle, !onMedia {
            Text("@\(handle)")
                .font(.system(.caption2, design: font))
                .foregroundStyle(Color.secondary.opacity(0.7))
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
    }

    /// "…" opens the native Options-style menu. The glass disc is a sibling *behind* a plain
    /// Menu label (not the label itself), and the Menu gets the app's colour scheme: the menu
    /// then presents above the Tools accessory / tab bar instead of morphing out of a glass
    /// element inside the clipped, forced-dark media card.
    private func moreButton(onMedia: Bool) -> some View {
        ZStack {
            Circle()
                .fill(Color.clear)
                .frame(width: 36, height: 36)
                .modulaGlass(in: Circle(), interactive: false, specular: true)
                .accessibilityHidden(true)
            PostMenuButton(makeRequest: { menuRequest(anchor: $0) }) {
                Image(systemName: "ellipsis")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(onMedia ? Color.white : Color.primary)
                    .frame(width: PostGestureThresholds.minimumHitTarget, height: PostGestureThresholds.minimumHitTarget)
                    .contentShape(Circle())
            }
            .environment(\.colorScheme, appScheme)
        }
        .frame(width: PostGestureThresholds.minimumHitTarget, height: PostGestureThresholds.minimumHitTarget)
        .accessibilityIdentifier("post.more.\(post.id)")
    }

    private func menuRequest(anchor: CGRect) -> PostMenuRequest {
        // Find 180: the menu is the explicit escape from inline suppression
        // (a preferred language, or a reading too unsure to name), judged
        // on the plain string the translation block renders.
        let translatable = PostMenuTranslationPolicy.isOffered(text: post.text, alreadyShowing: showsTranslation)
        return PostMenuRequest(
            post: post,
            isOwn: isOwnPost,
            anchor: anchor,
            hooks: PostMenuHooks(
                onSave: {
                    saveBounce += 1
                    onSave()
                },
                onShare: share,
                onTranslate: translatable ? {
                    withAnimation(calm ? nil : .snappy) { showsTranslation = true }
                } : nil,
                onContextAction: onContextAction
            )
        )
    }

    // MARK: Caption

    private func captionBlock(_ canonical: ModulaPost, pages: [ModulaAttachment], current: Int, isVideo: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            reactionSummaryChip(onMedia: true)
            if let text = post.text, !text.isEmpty {
                Text(ModulaRichText.attributed(text, revealSpoilers: false))
                    .font(.system(.subheadline, design: font))
                    .foregroundStyle(.white)
                    .tint(app.appearance.liveAccent.mix(with: .white, by: 0.55))
                    .lineLimit(captionExpanded ? 8 : 2)
                    .multilineTextAlignment(.leading)
                    .shadow(color: .black.opacity(0.45), radius: 3, y: 1)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if text.count < 90 {
                            onOpenPost()
                        } else if captionExpanded {
                            withAnimation(calm ? nil : .snappy) { captionExpanded = false }
                        } else {
                            withAnimation(calm ? nil : .snappy) { captionExpanded = true }
                        }
                    }
                    .accessibilityLabel(ModulaRichText.plainText(text))
                    .accessibilityHint("Opens the full post")
                    .accessibilityIdentifier("post.open.\(post.id)")
            }
            let chips: [(String, String)] = [
                canonical.context.audioTitle.map { ("music.note", $0) },
                canonical.context.location.map { ("mappin.and.ellipse", $0) },
                canonical.context.module.map { ("shippingbox.fill", $0.name ?? $0.id) },
            ].compactMap { $0 }
            if !chips.isEmpty {
                HStack(spacing: 6) {
                    ForEach(Array(chips.enumerated()), id: \.offset) { index, chip in
                        // Only the module and location chips have destinations; the
                        // audio chip used to be a Button whose action did nothing.
                        if chip.0 == "shippingbox.fill", let module = canonical.context.module {
                            Button {
                                onOpenModule?(module)
                            } label: {
                                chipLabel(chip)
                            }
                            .buttonStyle(.plain)
                        } else if chip.0 == "mappin.and.ellipse" {
                            Button {
                                app.navigation.push(.search(.section(.posts, chip.1)))
                            } label: {
                                chipLabel(chip)
                            }
                            .buttonStyle(.plain)
                        } else {
                            chipLabel(chip)
                        }
                    }
                }
            }
            if pages.count > 1 {
                HStack(spacing: 5) {
                    ForEach(0..<pages.count, id: \.self) { index in
                        Button {
                            withAnimation(calm ? nil : .snappy) { page = index }
                            HapticEngine.shared.play(.selection)
                        } label: {
                            Capsule()
                                .fill(.white.opacity(index == current ? 0.95 : 0.4))
                                .frame(width: index == current ? 18 : 7, height: 7)
                                .frame(minWidth: 18, minHeight: 18)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Go to item \(index + 1)")
                    }
                }
                .frame(maxWidth: .infinity)
                .animation(calm ? nil : .snappy, value: current)
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 70)
        // Leave room for the slim comment strip overlay.
        .padding(.bottom, isVideo ? 64 : 48)
    }

    private func chipLabel(_ chip: (String, String)) -> some View {
        Label(chip.1, systemImage: chip.0)
            .font(.system(.caption2, design: font, weight: .semibold))
            .lineLimit(1)
            .minimumScaleFactor(0.75)
            .labelStyle(TightLabelStyle())
            .foregroundStyle(.white)
            .padding(.horizontal, 10).padding(.vertical, 6)
            .modulaGlass(in: Capsule(), interactive: true)
    }

    // MARK: Rail

    private var reacted: Bool { post.liked || post.viewerReaction != nil }
    private var reactionCount: Int { max(post.reactionCount, post.likeCount) }

    private func rail(expandable: ModulaAttachment?, gallery: [ModulaAttachment]) -> some View {
        VStack(spacing: 0) {
            heartControl(vertical: true)
            if showsCommentAffordances {
                railButton("Comment", symbol: "bubble.right.fill", count: post.replyCount, active: false) {
                    HapticEngine.shared.play(.contextOpen)
                    onComment()
                }
                .accessibilityIdentifier("home.action.comment.\(post.id)")
            }
            railButton(post.saved ? "Unsave" : "Save", symbol: post.saved ? "bookmark.fill" : "bookmark", count: 0, active: post.saved, tint: .white) {
                saveBounce += 1
                HapticEngine.shared.play(.confirmation)
                onSave()
            }
                .accessibilityIdentifier("home.action.save.\(post.id)")
            // No count: the repost count belongs to Repost (see the pill row and
            // PostActionRail, where Share carries no count).
            railButton("Share", symbol: "paperplane.fill", count: 0, active: false) {
                HapticEngine.shared.play(.contextOpen)
                share()
            }
            if let expandable {
                railButton("Open full-screen player", symbol: "arrow.up.left.and.arrow.down.right", count: 0, active: false) {
                    viewer = ImmersiveViewerItem(attachment: expandable, gallery: gallery)
                }
            }
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 2)
        .modulaGlass(in: Capsule(), interactive: false, specular: true)
        .overlay {
            if !calm {
                Capsule()
                    .strokeBorder(
                        AngularGradient(colors: [glow.opacity(0.55), .white.opacity(0.15), glow.opacity(0.35), .clear, glow.opacity(0.55)], center: .center),
                        lineWidth: 1
                    )
                    .opacity(0.85)
                    .allowsHitTesting(false)
            }
        }
        .shadow(color: glow.opacity(calm ? 0 : 0.35), radius: 10, y: 0)
        // Keep clear of the Edge Loop "For You" tab.
        .padding(.trailing, max(10, trailingInteractionInset * 0.35 + 6))
        .padding(.bottom, 36)
        // Swipe down on the rail: the menu grows out of where the finger is; keep sliding to pick.

        .accessibilityElement(children: .contain)
        .accessibilityLabel("Post actions")
        .accessibilityIdentifier("post.action.rail.\(post.id)")
    }

    private func railButton(_ title: String, symbol: String, count: Int, active: Bool, tint: Color? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 1) {
                Image(systemName: symbol)
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(active ? (tint ?? .white) : .white)
                    .contentTransition(.symbolEffect(.replace))
                    .symbolEffect(.bounce, value: symbol.contains("bookmark") ? saveBounce : 0)
                if let text = ModulaCountFormat.compact(count) {
                    Text(text)
                        .font(.system(size: 10, weight: .semibold, design: font).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.9))
                        .contentTransition(.numericText())
                }
            }
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
        // Press scale from the button style. A zero-distance DragGesture used to sit on every
        // button: it raced the tap (taps felt like they needed a hard press), blocked scroll
        // starts, and rewrote card state on every touch.
        .buttonStyle(ModulaPressStyle(scale: 0.82, haptic: nil))
        .accessibilityLabel(title)
        .accessibilityValue(count > 0 ? "\(count)" : "")
    }

    /// Heart: tap toggles, long-press opens the picker; keep holding and slide to preview, release to apply.
    private func heartControl(vertical: Bool) -> some View {
        let emoji = reacted ? PostEmojiReactionStore.shared.emoji(for: post.id) : nil
        let symbol = post.viewerReaction.flatMap { $0 == .like ? nil : $0.systemImage } ?? (reacted ? "heart.fill" : "heart")
        let likeName = reacted ? (emoji.map { "Reacted \($0)" } ?? post.viewerReaction?.accessibilityName ?? "Liked") : "Like"
        return heartGlyphs(vertical: vertical, emoji: emoji, symbol: symbol)
            .contentShape(Rectangle())
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(space)) } action: { heartFrame = $0 }
            .onTapGesture(perform: tapHeart)
            .exclusiveReactionLongPress(perform: openReactionPicker)
            .simultaneousGesture(reactionScrub)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(likeName)
            .accessibilityValue(reactionCount > 0 ? "\(reactionCount)" : "")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { onLike() }
            .accessibilityHint("Tap to like. Touch and hold for more reactions.")
            .accessibilityIdentifier("home.action.like.\(post.id)")
    }

    @ViewBuilder
    private func heartGlyphs(vertical: Bool, emoji: String?, symbol: String) -> some View {
        if vertical {
            VStack(spacing: 1) { heartGlyph(emoji: emoji, symbol: symbol, size: 21, onMedia: true); heartCount(onMedia: true) }
                .frame(width: 44, height: 46)
        } else {
            HStack(spacing: 5) { heartGlyph(emoji: emoji, symbol: symbol, size: 19, onMedia: false); heartCount(onMedia: false) }
                .frame(minWidth: 44, minHeight: 44)
                .padding(.horizontal, 4)
        }
    }

    private func tapHeart() {
        guard !suppressHeartTap else { return }
        if showsReactions { closePicker(); return }
        onLike()
        if !reacted {
            heartBurst += 1
            HapticEngine.shared.play(.confirmation)
        } else {
            HapticEngine.shared.play(.selection)
        }
    }

    private func openReactionPicker() {
        guard !showsReactions else { return }
        suppressHeartTap = true
        HapticEngine.shared.play(.contextOpen)
        withAnimation(calm ? nil : .spring(response: 0.3, dampingFraction: 0.72)) { showsReactions = true }
    }

    private var reactionScrub: some Gesture {
        LongPressGesture(minimumDuration: PostGestureThresholds.reactionLongPressDuration)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named(space)))
            .onChanged { value in
                switch value {
                case .second(true, let drag):
                    if !showsReactions { openReactionPicker() }
                    if let drag { hover(at: drag.location) }
                default:
                    break
                }
            }
            .onEnded { value in
                var velocity = CGSize.zero
                var releasePoint: CGPoint?
                if case .second(true, let drag?) = value { velocity = drag.velocity; releasePoint = drag.location }
                let flung = velocity.height < -650
                let target = hoveredReaction ?? (flung ? nearestReaction() : nil)
                if let target {
                    if target == "+" { openGrid() } else { apply(.custom(target), fling: flung) }
                } else if scrubEndedAwayFromPicker(at: releasePoint ?? fingerPoint) {
                    // Scrubbed away and released with nothing picked: close the
                    // picker instead of leaving it open with the feed scroll
                    // lock latched. apply() and openGrid() already close the
                    // picker on the target path, so only this path changes.
                    closePicker()
                }
                hoveredReaction = nil
                fingerPoint = nil
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(120))
                    suppressHeartTap = false
                }
            }
    }

    @ViewBuilder
    private func heartGlyph(emoji: String?, symbol: String, size: CGFloat, onMedia: Bool) -> some View {
        if let emoji {
            Text(emoji).font(.system(size: size))
        } else {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(reacted ? Color(red: 1, green: 0.27, blue: 0.4) : (onMedia ? Color.white : Color.secondary))
                .contentTransition(.symbolEffect(.replace))
                .symbolEffect(.bounce, value: reacted)
        }
    }

    @ViewBuilder
    private func heartCount(onMedia: Bool) -> some View {
        // The summary chip carries the total when it's visible, so the number never shows twice.
        if !(reactionCount > 0 && !topReactionEmojis.isEmpty), let text = ModulaCountFormat.compact(reactionCount) {
            Text(text)
                .font(.system(size: onMedia ? 10 : 12, weight: .semibold, design: font).monospacedDigit())
                .foregroundStyle(onMedia ? .white.opacity(0.9) : .secondary)
        }
    }

    /// True when the scrub finger ended away from every picker affordance --
    /// off the heart and off the reaction band -- so releasing with no target
    /// is a cancel, not an open-then-tap. A nil point (no drag observed) means
    /// a bare long-press-and-release, which keeps the picker open for a tap.
    private func scrubEndedAwayFromPicker(at point: CGPoint?) -> Bool {
        guard let point else { return false }
        if heartFrame.insetBy(dx: -8, dy: -8).contains(point) { return false }
        if reactionBand?.contains(point) ?? false { return false }
        return true
    }

    /// Band around the bar where the finger magnifies emoji; outside it, releasing cancels.
    private var reactionBand: CGRect? {
        let frames = reactionFrames.values
        guard let first = frames.first else { return nil }
        let union = frames.dropFirst().reduce(first) { $0.union($1) }
        return union.insetBy(dx: -24, dy: -60)
    }

    private func nearestReaction(to point: CGPoint? = nil) -> String? {
        guard let x = (point ?? fingerPoint)?.x else { return nil }
        return reactionFrames.min { abs($0.value.midX - x) < abs($1.value.midX - x) }?.key
    }

    private func hover(at point: CGPoint) {
        fingerPoint = point
        let hit = (reactionBand?.contains(point) ?? false) ? nearestReaction(to: point) : nil
        if hit != hoveredReaction {
            hoveredReaction = hit
            if hit != nil { HapticEngine.shared.play(.selection) }
        }
    }

    private func apply(_ option: PostEmojiReaction, fling: Bool = false) {
        HapticEngine.shared.play(fling ? .success : .confirmation)
        let origin = reactionFrames[option.emoji].map { CGPoint(x: $0.midX, y: $0.midY) }
            ?? CGPoint(x: heartFrame.midX, y: heartFrame.midY)
        PostEmojiReactionStore.shared.set(option.emoji == PostEmojiReaction.heart.emoji ? nil : option.emoji, for: post.id)
        closePicker()
        heartBurst += option.emoji == PostEmojiReaction.heart.emoji && !fling ? 1 : 0
        if !calm {
            let burst = ReactionBurst(emoji: option.emoji, origin: origin, fling: fling)
            bursts.append(burst)
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(900))
                bursts.removeAll { $0.id == burst.id }
            }
        }
        Task { await app.postActions.setReaction(post, reaction: option.reaction) }
    }

    // MARK: Reaction summary

    private var topReactionEmojis: [String] { Self.topReactionEmojis(for: post) }

    /// Top three emoji on a post: server breakdown first, then the viewer's own pick.
    /// Static so media clearance (and Home prefetch) sees the same chip the card renders.
    @MainActor
    private static func topReactionEmojis(for post: SocialPost) -> [String] {
        let reacted = post.liked || post.viewerReaction != nil
        let reactionCount = max(post.reactionCount, post.likeCount)
        var list: [String] = []
        if let summary = post.engagement.reactionSummary {
            for (kind, count) in summary.breakdown.sorted(by: { $0.value > $1.value }) where count > 0 {
                list.append(kind.emoji)
            }
        }
        if reacted {
            let mine = PostEmojiReactionStore.shared.emoji(for: post.id) ?? post.viewerReaction?.emoji ?? "❤️"
            if !list.contains(mine) { list.insert(mine, at: 0) }
        }
        if list.isEmpty && reactionCount > 0 { list = ["❤️"] }
        var seen = Set<String>()
        return list.filter { seen.insert($0).inserted }.prefix(3).map { $0 }
    }

    @ViewBuilder
    private func reactionSummaryChip(onMedia: Bool) -> some View {
        let emojis = topReactionEmojis
        if reactionCount > 0, !emojis.isEmpty {
            Button(action: openReactors) {
                // Stacked top emoji + total, one glass element (the heart drops its own count).
                ModulaReactionSummaryLabel(emojis: emojis, count: reactionCount, onMedia: onMedia)
                    .animation(calm ? nil : .spring(response: 0.3, dampingFraction: 0.7), value: emojis)
            }
            .buttonStyle(.modulaPress)
            .accessibilityLabel("\(reactionCount) reactions: \(emojis.joined(separator: " "))")
            .accessibilityHint("Shows who reacted")
            .accessibilityIdentifier("post.reaction.summary.\(post.id)")
        }
    }

    private func openReactors() {
        if app.postActions.capabilities.reactionsList || app.postActions.capabilities.reactionsSummary {
            app.navigation.push(.post(post.id, .reactions))
            HapticEngine.shared.play(.navigation)
        }
        // No likes people-list exists (F-D3): the old capability-gated push to
        // the placeholder .likes section was removed with the section.
    }

    private func openGrid() {
        closePicker()
        HapticEngine.shared.play(.contextOpen)
        showsReactionGrid = true
    }

    private func closePicker() {
        withAnimation(calm ? nil : .snappy(duration: 0.2)) { showsReactions = false }
        hoveredReaction = nil
        fingerPoint = nil
    }

    // MARK: Reaction picker layer

    @ViewBuilder
    private var pickerLayer: some View {
        if showsReactions {
            ZStack {
                // Full-screen tap-outside scrim (same pattern as the text-card
                // picker in PostComponents): the old card-sized scrim left no
                // way out once the feed scroll lock latched -- a tap anywhere
                // outside the card could not reach it, and with scrolling
                // disabled the row could never scroll off-screen to unmount
                // and reset. The bar stays above the scrim, so picks still land.
                GeometryReader { geo in
                    let origin = geo.frame(in: .global).origin
                    let screenSize = UIScreen.main.bounds.size
                    Color.black.opacity(0.001)
                        .contentShape(Rectangle())
                        .onTapGesture { closePicker() }
                        .accessibilityHidden(true)
                        .frame(width: screenSize.width, height: screenSize.height)
                        .offset(x: -origin.x, y: -origin.y)
                }
                GeometryReader { geo in
                    ZStack {
                        // Round 62: anchored to the heart (directly above it, aligned to it) and clamped
                        // to the card's edges, instead of floating over the middle of the post.
                        let barCenter = ImmersiveReactionPlacement.center(heart: heartFrame, barSize: barSize, container: geo.size)
                        reactionBar
                            .onGeometryChange(for: CGSize.self) { $0.size } action: { barSize = $0 }
                            .position(barCenter)
                            // Grows out of the heart.
                            .transition(calm ? .opacity : .scale(scale: 0.12, anchor: heartAnchor(barCenter: barCenter)).combined(with: .opacity))
                    }
                }
            }
            .transition(.opacity)
        }
    }

    private func heartAnchor(barCenter: CGPoint) -> UnitPoint {
        let size = barSize == .zero ? CGSize(width: 330, height: 52) : barSize
        return UnitPoint(
            x: (heartFrame.midX - (barCenter.x - size.width / 2)) / size.width,
            y: (heartFrame.midY - (barCenter.y - size.height / 2)) / size.height
        )
    }

    private var reactionBar: some View {
        // Shared strip (same component as the comments sheet and Reels).
        ModulaReactionPicker(
            options: PostEmojiReaction.quick.map { ModulaEmojiReactionOption(id: $0.emoji, emoji: $0.emoji, title: $0.title) },
            selectedID: reacted ? (PostEmojiReactionStore.shared.emoji(for: post.id) ?? post.viewerReaction?.emoji ?? PostEmojiReaction.heart.emoji) : nil,
            hoveredID: hoveredReaction,
            coordinateSpace: space,
            onFrame: { id, frame in reactionFrames[id] = frame },
            onPick: { apply(.custom($0.emoji)) },
            onMore: { openGrid() }
        )
        .accessibilityIdentifier("post.reaction.picker")
    }

    private func perform(_ action: ModulaContextAction) {
        if let onContextAction { onContextAction(action); return }
        switch action.id {
        case "share": share()
        case "copy-link": PostSharing.copyLink(post, app: app)
        case "save": onSave()
        case "save-collection": app.navigation.presented = .collectionPicker(postID: post.id)
        default: break
        }
    }

    private func share() {
        if let onShare { onShare() } else { onRepost() }
    }

    // MARK: Comment strip (blended — no nested glass pill)

    /// Slim affordance on media cards, drawn over the bottom gradient (left of the rail).
    private func mediaCommentStrip(isVideo: Bool) -> some View {
        Button(action: onComment) {
            HStack(spacing: 8) {
                if let profile = app.profile.ownProfile {
                    ModulaAvatar(initials: profile.initials, url: profile.avatarURL, size: 18)
                } else {
                    Image(systemName: "person.crop.circle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(.white.opacity(0.85))
                        .frame(width: 22, height: 22)
                }
                Text(post.replyCount > 0 ? "View comments" : "Add a comment…")
                    .font(.system(.caption, design: font, weight: .medium))
                    .foregroundStyle(.white.opacity(0.88))
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white.opacity(0.55))
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(.white.opacity(0.09), in: Capsule())
        }
        .buttonStyle(.plain)
        .padding(.leading, 12)
        .padding(.trailing, 62 + max(0, trailingInteractionInset * 0.25))
        .padding(.bottom, isVideo ? 28 : 10)
        // UIKit simultaneous: a scroll that starts on this strip still
        // scrolls; only a clear upward flick opens comments.
        .gesture(ModulaSimultaneousDrag(
            minimumDistance: PostGestureThresholds.dragActivationDistance,
            onEnded: { value in
                if value.translation.height < -PostGestureThresholds.commentSheetThreshold {
                    HapticEngine.shared.play(.contextOpen)
                    onComment()
                }
            }))
        .accessibilityLabel("Add a comment")
        .accessibilityHint("Opens comments. Swipe up to open.")
        .accessibilityIdentifier("post.comment.prompt.\(post.id)")
    }

    /// Slim strip for text/link/audio/doc cards — same capsule as the media strip,
    /// tinted for the card surface instead of the media gradient.
    private var commentBar: some View {
        Button(action: onComment) {
            HStack(spacing: 8) {
                if let profile = app.profile.ownProfile {
                    ModulaAvatar(initials: profile.initials, url: profile.avatarURL, size: 18)
                } else {
                    Image(systemName: "person.crop.circle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(Color.secondary)
                        .frame(width: 22, height: 22)
                }
                Text("Add a comment…")
                    .font(.system(.caption, design: font, weight: .medium))
                    .foregroundStyle(Color.secondary.opacity(0.8))
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .modulaGlass(in: Capsule(), interactive: false)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        // UIKit simultaneous: a scroll that starts on this strip still
        // scrolls; only a clear upward flick opens comments.
        .gesture(ModulaSimultaneousDrag(
            minimumDistance: PostGestureThresholds.dragActivationDistance,
            onEnded: { value in
                if value.translation.height < -PostGestureThresholds.commentSheetThreshold {
                    HapticEngine.shared.play(.contextOpen)
                    onComment()
                }
            }))
        .accessibilityLabel("Add a comment")
        .accessibilityHint("Opens comments. Swipe up to open.")
        .accessibilityIdentifier("post.comment.prompt.\(post.id)")
    }

    @ViewBuilder
    private func extraBlocks(_ canonical: ModulaPost) -> some View {
        ForEach(canonical.content.filter { !$0.isMediaFirst }) { block in
            if case .link(let value) = block {
                ModulaLinkPreview(content: value, onOpen: { openURL($0) }, embedded: true)
                    .padding(.horizontal, 4)
            }
        }
        // Round 11: poll + quoted post under media posts too.
        PostExtras(post: post)
            .padding(.horizontal, 4)
    }

    // MARK: Detail screen

    /// The opened post. One shell, designed per variant: media gets a
    /// clean full-bleed hero with the story lapping it, writing gets an
    /// editorial page where the words are the picture, and polls, quotes,
    /// articles, links, audio and files keep their own real renderers in
    /// the same identity-to-conversation rhythm. Nothing is overlaid on a
    /// picture except the controls that belong to the picture itself.
    @ViewBuilder
    private func detailCard(_ canonical: ModulaPost, pages: [ModulaAttachment]) -> some View {
        let variant = detailVariant(canonical, pages: pages)
        // One content plan for every variant: the hierarchy changes,
        // what the payload carries never does.
        let plan = PostDetailContentPlan.resolve(
            post: canonical,
            heroPages: pages,
            variant: variant,
            hasArticle: post.article != nil,
            hasText: post.text?.isEmpty == false)
        if variant.isMediaHero, !pages.isEmpty {
            let current = min(max(page ?? 0, 0), pages.count - 1)
            let missing = pages.allSatisfy(\.isMissingMedia)
            VStack(alignment: .leading, spacing: 0) {
                detailMediaHero(pages: pages, current: current, variant: variant, missing: missing)
                detailStorySheet(variant: variant, plan: plan, currentAttachment: pages[current])
                    .padding(.top, -detailSheetOverlap(pages: pages, variant: variant, missing: missing))
            }
        } else {
            detailWriting(variant: variant, plan: plan)
        }
    }

    private func detailVariant(_ canonical: ModulaPost, pages: [ModulaAttachment]) -> PostDetailVariant {
        PostDetailLayoutPolicy.variant(
            heroKinds: pages.map(\.kind),
            attachmentKinds: canonical.content.compactMap { $0.attachment?.kind },
            hasArticle: post.article != nil,
            hasPoll: post.poll != nil,
            hasQuote: post.quoted != nil,
            hasLink: post.link != nil,
            hasModule: canonical.context.module != nil)
    }

    private var detailCanvas: Color {
        ModulaPalette.resolve(app.appearance, scheme: appScheme).canvas
    }

    /// A whisper of the post's own glow colour (the accent when the
    /// payload carries none), gone by the time the conversation starts.
    /// A static gradient, never a sampled blur: no image is processed,
    /// nothing is recomputed while scrolling, and Reduce Transparency
    /// removes it outright.
    private var detailAmbience: LinearGradient {
        LinearGradient(stops: [
            .init(color: glow.opacity(reduceTransparency ? 0 : 0.14), location: 0),
            .init(color: glow.opacity(reduceTransparency ? 0 : 0.05), location: 0.42),
            .init(color: .clear, location: 1)
        ], startPoint: .top, endPoint: .bottom)
    }

    private func detailSheetOverlap(pages: [ModulaAttachment], variant: PostDetailVariant, missing: Bool) -> CGFloat {
        PostDetailLayoutPolicy.sheetOverlap(
            variant: variant,
            isMissingMedia: missing,
            containsVideo: pages.contains { $0.kind == .video },
            aspectRatio: stageRatio(pages.first))
    }

    private func detailMediaHero(pages: [ModulaAttachment], current: Int, variant: PostDetailVariant, missing: Bool) -> some View {
        let overlap = detailSheetOverlap(pages: pages, variant: variant, missing: missing)
        return mediaStageBase(pages: pages)
            .environment(\.colorScheme, .dark)
            .overlay(alignment: .topTrailing) {
                if pages.count > 1 {
                    Text("\(current + 1) of \(pages.count)")
                        .font(.system(.caption2, design: font, weight: .bold).monospacedDigit())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .frame(minHeight: 28)
                        // Dark-tinted glass in the dark scheme, whatever
                        // the app is wearing: white words on a white
                        // picture in light mode were the review's worry.
                        .modulaGlass(in: Capsule(), interactive: false, tint: .black)
                        .environment(\.colorScheme, .dark)
                        .padding(.trailing, ModulaLayout.contentInset)
                        .padding(.top, detailTopClearance + 10)
                        .accessibilityLabel("Item \(current + 1) of \(pages.count)")
                }
            }
            .overlay(alignment: .bottom) {
                if pages.count > 1 {
                    detailPageDots(pages: pages, current: current)
                        .padding(.bottom, overlap + 2)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if PostDetailLayoutPolicy.showsVideoExpand(current: pages[current]) {
                    Button {
                        viewer = ImmersiveViewerItem(attachment: pages[current], gallery: pages)
                        HapticEngine.shared.play(.contextOpen)
                    } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .contentShape(Circle())
                            .modulaGlass(in: Circle(), interactive: true, tint: .black, specular: true)
                    }
                    .buttonStyle(.plain)
                    .environment(\.colorScheme, .dark)
                    .padding(.trailing, ModulaLayout.contentInset)
                    // Clear of the player's own progress at the bottom
                    // edge, and of the page dots in a mixed gallery.
                    .padding(.bottom, pages.count > 1 ? 52 : 34)
                    .accessibilityLabel("Open full-screen player")
                    .accessibilityIdentifier("post.detail.video.expand")
                }
            }
            .postMenuLongPress(enabled: !showsReactions && !suppressHeartTap, previewStyle: .immersive) { menuRequest(anchor: $0) }
            .environment(\.colorScheme, appScheme)
            .modulaZoomSource(id: "viewer", namespace: viewerZoom)
            // Bool output: the bar changes scheme once when the hero
            // arrives or leaves, never per scroll frame.
            .onGeometryChange(for: Bool.self) { [detailTopClearance, missing] proxy in
                !missing && PostDetailLayoutPolicy.heroUnderChrome(
                    frame: proxy.frame(in: .global), topClearance: detailTopClearance)
            } action: { onDetailHeroUnderChrome?($0) }
            .onDisappear { onDetailHeroUnderChrome?(false) }
            .accessibilityIdentifier("post.detail.hero")
    }

    private func detailPageDots(pages: [ModulaAttachment], current: Int) -> some View {
        HStack(spacing: 0) {
            ForEach(pages.indices, id: \.self) { index in
                Button {
                    withAnimation(calm ? nil : .snappy) { page = index }
                    HapticEngine.shared.play(.selection)
                } label: {
                    Capsule()
                        .fill(.white.opacity(index == current ? 0.98 : 0.62))
                        .frame(width: index == current ? 20 : 7, height: 7)
                        // A dark edge as well as the shadow, so a dot
                        // still exists on a bright picture.
                        .overlay { Capsule().strokeBorder(.black.opacity(0.28), lineWidth: 0.7) }
                        .shadow(color: .black.opacity(0.4), radius: 3, y: 1)
                        .frame(minWidth: PostDetailLayoutPolicy.pageDotTargetWidth(count: pages.count), minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Go to item \(index + 1) of \(pages.count)")
                .accessibilityAddTraits(index == current ? .isSelected : [])
            }
        }
        .animation(calm ? nil : .snappy, value: current)
    }

    /// The story sheet: the app canvas itself, lapped over the picture
    /// with one continuous corner, so the post, its actions and the
    /// comments below are one surface instead of stacked bands.
    private func detailStorySheet(variant: PostDetailVariant, plan: PostDetailContentPlan, currentAttachment: ModulaAttachment) -> some View {
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: 28, bottomLeadingRadius: 0,
            bottomTrailingRadius: 0, topTrailingRadius: 28, style: .continuous)
        return VStack(alignment: .leading, spacing: 16) {
            detailIdentity
            detailWritingContent(variant: variant, plan: plan)
            detailAltText(currentAttachment)
            detailContext(location: plan.location)
            detailActionDock
        }
        .padding(.horizontal, ModulaLayout.contentInset)
        .padding(.top, 20)
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack {
                detailCanvas
                detailAmbience
            }
            .clipShape(shape)
        }
        .accessibilityIdentifier("post.detail.sheet")
    }

    /// Writing, article, poll, quote, link, audio, file and module
    /// posts: an editorial page under the floating bar, never an empty
    /// media stage with the words apologising underneath.
    private func detailWriting(variant: PostDetailVariant, plan: PostDetailContentPlan) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            // The long-press menu owns the writing, never the dock:
            // holding the heart must open the reaction picker.
            VStack(alignment: .leading, spacing: 18) {
                if let eyebrow = variant.eyebrow {
                    Label(eyebrow.title, systemImage: eyebrow.symbol)
                        .font(.system(.caption, design: font, weight: .bold))
                        .foregroundStyle(app.appearance.liveAccent)
                        .textCase(.uppercase)
                        .accessibilityAddTraits(.isHeader)
                }
                detailIdentity
                detailWritingContent(variant: variant, plan: plan)
                // The plan gives the place to this line alone, so an
                // attachment post keeps it without a duplicate chip.
                detailContext(location: plan.location)
            }
            .postMenuLongPress(enabled: !showsReactions && !suppressHeartTap, previewStyle: .immersive) { menuRequest(anchor: $0) }
            detailActionDock
        }
        .padding(.horizontal, ModulaLayout.contentInset)
        .padding(.top, detailTopClearance + 18)
        .padding(.bottom, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { detailAmbience.allowsHitTesting(false) }
        .accessibilityIdentifier("post.detail.writing")
    }

    /// Avatar, name, verification, affiliation, Page marker, handle and
    /// relative time, from the author payload alone. The avatar and the
    /// name are sibling controls and the affiliation badge is last, the
    /// same arrangement the byline uses everywhere else.
    @ViewBuilder
    private var detailIdentity: some View {
        if let author = post.author {
            HStack(alignment: .center, spacing: 12) {
                Button(action: onOpenAuthor) {
                    RingedAvatar(author: author, size: 50)
                }
                .buttonStyle(.plain)
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        Button(action: onOpenAuthor) {
                            Text(author.displayName)
                                .font(.system(.headline, design: font, weight: .semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(postTypeSize.isAccessibilitySize ? 3 : 1)
                                .multilineTextAlignment(.leading)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(author.displayName), @\(author.handle)\(author.page == nil ? "" : ", Page")")
                        .accessibilityHint("Opens this identity")
                        .accessibilityIdentifier("home.author.\(author.id)")
                        if author.effectiveBadge.isVerified {
                            VerificationBadgeView(badge: author.effectiveBadge, size: 15)
                        }
                        ProfileBadgeBylineIcon(badges: author.badges, size: 15)
                        if author.page != nil {
                            Text("Page")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.primary.opacity(0.06), in: Capsule())
                                .accessibilityHidden(true)
                        }
                        AffiliationBylineBadge(affiliations: author.affiliations, size: 16)
                    }
                    Text("@\(author.handle) · \(ActivityRelativeTime.string(from: post.createdAt))")
                        .font(.system(.subheadline, design: font))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .help(ModulaPostDateText.complete(post.createdAt))
                        .accessibilityLabel(ModulaPostDateText.posted(post.createdAt))
                }
                Spacer(minLength: 0)
            }
        }
    }

    /// The real content renderers, drawn from the plan's slots and
    /// nothing else. PostBody owns rich text, links, mentions,
    /// hashtags, spoilers and collapse, without its own extras: the
    /// note, poll and quote are the next slot, exactly once. The
    /// canonical renderer gets only the blocks the hero did not claim,
    /// in detail presentation, so a picture's audio, PDF, document,
    /// link and overflow media are all really there and the picture
    /// itself is never drawn twice.
    private func detailWritingContent(variant: PostDetailVariant, plan: PostDetailContentPlan) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(plan.slots) { slot in
                detailContentSlot(slot, variant: variant, plan: plan)
            }
        }
    }

    @ViewBuilder
    private func detailContentSlot(_ slot: PostDetailContentSlot, variant: PostDetailVariant, plan: PostDetailContentPlan) -> some View {
        switch slot {
        case .article:
            ArticleCard(post: post) { articleReader = post }
        case .text:
            // Display size only when the writing is the picture; a
            // caption under a hero stays at reading size.
            PostBody(post: post, detailDisplayText: !variant.isMediaHero, includesExtras: false,
                     includesInlineTranslation: !showsTranslation)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("post.detail.body")
        case .extras:
            PostExtras(post: post)
        case .translation:
            translationBlock
        case .featuredAudio(let attachment):
            ImmersiveMusicPlayer(attachment: attachment, onExpand: {
                viewer = ImmersiveViewerItem(attachment: attachment, gallery: [])
            }, embedded: true, shareGate: .post(post.id))
        case .sheetBlocks:
            // Detail, not feed: every attachment the payload carries,
            // never a "+2 attachments" promise.
            ModulaPostContentRenderer(
                post: plan.sheetPost,
                presentation: .detail,
                videoCoordinator: videoCoordinator,
                onOpenAttachment: { attachment in
                    if let media = post.media.first(where: { $0.id == attachment.id }) { onOpenMedia?(media) }
                },
                onOpenLink: { openURL($0) },
                onOpenModule: { onOpenModule?($0) },
                embeddedAttachments: true
            )
        case .module(let module):
            PostModuleChip(module: module) { onOpenModule?(module) }
        }
    }

    /// The author's own description of the picture on show, offered in
    /// the open instead of only to VoiceOver. Nothing renders when the
    /// payload carries no alt text.
    @ViewBuilder
    private func detailAltText(_ attachment: ModulaAttachment) -> some View {
        if let alt = attachment.accessibilityDescription, !alt.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Button {
                    withAnimation(calm ? nil : .snappy) { showsDetailAltText.toggle() }
                    HapticEngine.shared.play(.selection)
                } label: {
                    HStack(spacing: 6) {
                        Text("ALT")
                            .font(.caption2.weight(.heavy))
                        Text(showsDetailAltText ? "Hide image description" : "Image description")
                            .font(.footnote.weight(.semibold))
                        Image(systemName: showsDetailAltText ? "chevron.up" : "chevron.down")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 12)
                    .frame(minHeight: 44)
                    .contentShape(Capsule())
                    .background(Color.primary.opacity(0.06), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("post.detail.altText")
                if showsDetailAltText {
                    Text(alt)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .transition(.opacity)
                }
            }
            .onChange(of: attachment.id) { _, _ in showsDetailAltText = false }
        }
    }

    /// When, for whom, and where, in one quiet line. An unknown audience
    /// is not named, and the place is the real search it always was.
    @ViewBuilder
    private func detailContext(location: String?) -> some View {
        let layout = postTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
            : AnyLayout(HStackLayout(spacing: 14))
        layout {
            Text(post.createdAt.formatted(date: .abbreviated, time: .shortened))
                .accessibilityLabel(ModulaPostDateText.posted(post.createdAt))
            if let visibility = PostDetailLayoutPolicy.visibilityLabel(post.visibility) {
                Label(visibility.title, systemImage: visibility.symbol)
            }
            if post.isEdited {
                Label("Edited", systemImage: "pencil")
            }
            if let location {
                Button {
                    app.navigation.push(.search(.section(.posts, location)))
                    HapticEngine.shared.play(.navigation)
                } label: {
                    Label(location, systemImage: "mappin.and.ellipse")
                        .lineLimit(1)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Searches posts from this place")
            }
            if !postTypeSize.isAccessibilitySize {
                Spacer(minLength: 0)
            }
        }
        .font(.system(.footnote, design: font, weight: .medium))
        .foregroundStyle(.secondary)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("post.detail.context")
    }

    /// One glass dock for every variant, in the sheet instead of a rail
    /// floating over the picture: react with the real summary, comment,
    /// repost, save and share. The comment button focuses the inline
    /// composer below; counts are the server's, and an active action is
    /// filled and backed, never colour alone.
    private var detailActionDock: some View {
        Group {
            if postTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 4) {
                        heartControl(vertical: false)
                        reactionSummaryChip(onMedia: false)
                        Spacer(minLength: 0)
                    }
                    HStack(spacing: 4) {
                        detailDockButtons
                    }
                }
            } else {
                HStack(spacing: 2) {
                    heartControl(vertical: false)
                    reactionSummaryChip(onMedia: false)
                    Spacer(minLength: 4)
                    detailDockButtons
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modulaGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous), interactive: false, specular: true)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Post actions")
        .accessibilityIdentifier("post.detail.actions")
    }

    @ViewBuilder
    private var detailDockButtons: some View {
        detailActionButton("Comment", symbol: "bubble.right", count: post.replyCount, active: false) {
            onComment()
        }
        .accessibilityIdentifier("home.action.comment.\(post.id)")
        .accessibilityHint("Moves to the comments and opens the composer")
        detailActionButton("Repost", symbol: "arrow.2.squarepath", count: post.repostCount, active: post.reposted) {
            onRepost()
        }
        .accessibilityIdentifier("home.action.repost.\(post.id)")
        detailActionButton(post.saved ? "Unsave" : "Save", symbol: post.saved ? "bookmark.fill" : "bookmark", count: 0, active: post.saved) {
            saveBounce += 1
            onSave()
        }
        .accessibilityIdentifier("home.action.save.\(post.id)")
        detailActionButton("Share", symbol: "paperplane", count: 0, active: false) {
            share()
        }
        .accessibilityIdentifier("home.action.share.\(post.id)")
    }

    private func detailActionButton(_ title: String, symbol: String, count: Int, active: Bool, action: @escaping () -> Void) -> some View {
        Button {
            HapticEngine.shared.play(.selection)
            action()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 17, weight: .semibold))
                    .contentTransition(.symbolEffect(.replace))
                    .symbolEffect(.bounce, value: symbol.contains("bookmark") ? saveBounce : active ? 1 : 0)
                if let text = ModulaCountFormat.compact(count) {
                    Text(text)
                        .font(.system(.footnote, design: font, weight: .semibold).monospacedDigit())
                        .contentTransition(.numericText())
                }
            }
            .foregroundStyle(active ? Color.primary : Color.secondary)
            .padding(.horizontal, 10)
            .frame(minWidth: 44, minHeight: 44)
            .background(active ? Color.primary.opacity(0.09) : .clear, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(ModulaPressStyle(scale: 0.9, haptic: nil))
        .accessibilityLabel(title)
        .accessibilityValue(count > 0 ? "\(count)" : "")
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    // MARK: Text card

    @ViewBuilder
    private func textCard(_ canonical: ModulaPost) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center, spacing: 10) {
                    authorButton(canonical, onMedia: false)
                    Spacer(minLength: 6)
                    if !isDetail { moreButton(onMedia: false) }
                }
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 8)

                if post.article != nil {
                    // P12: long-form posts render as an article card that opens the reader.
                    ArticleCard(post: post) { articleReader = post }
                        .padding(.horizontal, 14)
                        .padding(.bottom, 10)
                } else if post.text?.isEmpty == false {
                    PostBody(post: post, includesInlineTranslation: !showsTranslation)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 10)
                        .contentShape(Rectangle())
                        .onTapGesture(perform: onOpenPost)
                        .accessibilityAction(named: "Open Post", onOpenPost)
                        .accessibilityIdentifier("post.open.\(post.id)")
                }
                translationBlock
                    .padding(.horizontal, 4)
                    .padding(.bottom, showsTranslation ? 8 : 0)
                if post.text?.isEmpty ?? true {
                    // Text-less poll / quote posts (PostBody shows them when there is text).
                    PostExtras(post: post)
                        .padding(.horizontal, 14)
                        .padding(.bottom, 10)
                }

                Group {
                    if case .audio(let value)? = canonical.content.first {
                        ImmersiveMusicPlayer(attachment: value.attachment, onExpand: {
                            viewer = ImmersiveViewerItem(attachment: value.attachment, gallery: [])
                        }, embedded: true, shareGate: .post(post.id))
                    } else if !canonical.content.isEmpty || canonical.context.module != nil {
                        PostCanonicalContent(
                            source: post,
                            videoCoordinator: videoCoordinator,
                            onOpenAttachment: { attachment in
                                if let media = post.media.first(where: { $0.id == attachment.id }) { onOpenMedia?(media) }
                            },
                            onOpenModule: onOpenModule,
                            embeddedAttachments: true
                        )
                    }
                }
                .padding(.horizontal, 0)
                .padding(.bottom, 6)
            }
            .postMenuLongPress(enabled: !showsReactions && !suppressHeartTap, previewStyle: .immersive) { menuRequest(anchor: $0) }

            // Soft fade into the action band (one system — horizontal only).
            textActions
                .padding(.horizontal, 6)
                .padding(.top, 2)
                .padding(.bottom, 2)
                .overlay(alignment: .top) {
                    LinearGradient(colors: [Color.primary.opacity(0.06), .clear], startPoint: .top, endPoint: .bottom)
                        .frame(height: 1)
                        .padding(.horizontal, 14)
                        .allowsHitTesting(false)
                }

            if showsCommentAffordances {
                commentBar
                    .padding(.horizontal, 14)
                    .padding(.top, 2)
                    .padding(.bottom, 10)
            } else {
                Color.clear.frame(height: 6)
            }
        }
        .background {
            if !isDetail {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(reduceTransparency ? AnyShapeStyle(Color(uiColor: .secondarySystemBackground)) : AnyShapeStyle(.regularMaterial))
            }
        }
        .background {
            if !isDetail {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(LinearGradient(colors: [glow.opacity(0.08), .clear], startPoint: .topLeading, endPoint: .bottomTrailing))
            }
        }
        .overlay {
            if !isDetail {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(
                    LinearGradient(colors: [.white.opacity(0.45), Color.primary.opacity(0.05), .white.opacity(0.14)], startPoint: .topLeading, endPoint: .bottomTrailing),
                    lineWidth: 0.8
                )
                .allowsHitTesting(false)
            }
        }
        // Shadow cast by a plain shape with its interior cut out (the card stays translucent),
        // instead of shadowing the whole text/action subtree twice on every scroll frame.
        .background {
            if !isDetail {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(Color.black)
                    .shadow(color: glow.opacity(0.16), radius: 16, y: 6)
                    .shadow(color: .black.opacity(0.06), radius: 3, y: 1)
                    .mask(ModulaOutsideRoundedRect(radius: radius).fill(style: FillStyle(eoFill: true)))
                    .allowsHitTesting(false)
            }
        }
    }

    private var textActions: some View {
        HStack(spacing: isDetail ? 10 : 2) {
            heartControl(vertical: false)
                .foregroundStyle(.secondary)
            reactionSummaryChip(onMedia: false)
            if showsCommentAffordances {
                pillButton("Comment", symbol: "bubble.right", count: post.replyCount, active: false, action: onComment)
                    .accessibilityIdentifier("home.action.comment.\(post.id)")
            }
            pillButton("Repost", symbol: "arrow.2.squarepath", count: post.repostCount, active: post.reposted, action: onRepost)
                .accessibilityIdentifier("home.action.repost.\(post.id)")
            Spacer(minLength: 0)
            pillButton(post.saved ? "Unsave" : "Save", symbol: post.saved ? "bookmark.fill" : "bookmark", count: 0, active: post.saved, action: onSave)
                .accessibilityIdentifier("home.action.save.\(post.id)")
            pillButton("Share", symbol: "paperplane", count: 0, active: false, action: share)
        }
        .frame(minHeight: 40)
    }

    private func pillButton(_ title: String, symbol: String, count: Int, active: Bool, action: @escaping () -> Void) -> some View {
        Button {
            HapticEngine.shared.play(.selection)
            action()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 16, weight: .medium))
                    .contentTransition(.symbolEffect(.replace))
                    .symbolEffect(.bounce, value: active)
                if let text = ModulaCountFormat.compact(count) {
                    Text(text).font(.system(size: 12, weight: .semibold, design: font).monospacedDigit())
                        .contentTransition(.numericText())
                }
            }
            // Active state never uses the accent (no coral): Repost goes green, others primary.
            .foregroundStyle(active ? (title == "Repost" ? Color.green : Color.primary) : Color.secondary)
            .frame(minWidth: 40, minHeight: 40)
            .padding(.horizontal, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(ModulaPressStyle(scale: 0.9, haptic: nil))
        .accessibilityLabel(title)
        .accessibilityValue(count > 0 ? "\(count)" : "")
    }
}

// MARK: - Pieces

private struct TightLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) {
            configuration.icon
            configuration.title
        }
    }
}

/// Avatar with a gradient story-style ring.
struct RingedAvatar: View {
    let author: SocialAuthor?
    var size: CGFloat = 38
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        let accent = app.appearance.liveAccent
        ModulaAvatar(initials: author?.initials ?? "M", url: author?.avatarURL, size: size - 6, name: author?.displayName)
            .padding(3)
            .overlay {
                Circle().strokeBorder(
                    AngularGradient(colors: [accent, .pink, .orange, .yellow, .purple, accent], center: .center),
                    lineWidth: 2
                )
            }
            .frame(width: size, height: size)
    }
}

/// Glass context menu revealed by swiping down on the action rail (or the "…" button).
struct ImmersivePostContextPanel: View {
    let post: SocialPost
    var isOwnPost: Bool
    var capabilities: PostBackendCapabilities
    var onSelect: (ModulaContextAction) -> Void
    var onClose: () -> Void
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        let actions = PostContextActions.immersivePanel(isOwn: isOwnPost, saved: post.saved, capabilities: capabilities)
        let author = isOwnPost ? [] : PostContextActions.authorActions(capabilities: capabilities)
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Post")
                    .font(.system(.footnote, design: app.appearance.fontDesign, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 30, height: 30)
                        .background(Color.primary.opacity(0.08), in: Circle())
                        .frame(width: 44, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close")
            }
            .padding(.leading, 14)
            ForEach(actions) { action in
                row(action)
            }
            if let handle = post.author?.handle, !author.isEmpty {
                Divider().padding(.vertical, 4)
                Text("@\(handle)")
                    .font(.system(.footnote, design: app.appearance.fontDesign, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 4)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                    ForEach(author) { action in
                        Button { onSelect(action) } label: {
                            Label(action.title, systemImage: action.systemImage ?? "person")
                                .font(.system(.caption, design: app.appearance.fontDesign, weight: .semibold))
                                .lineLimit(1)
                                .foregroundStyle(action.role == .destructive ? Color.red : Color.primary)
                                .frame(maxWidth: .infinity)
                                .frame(height: 38)
                                .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(action.resolvedAccessibilityLabel)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 10)
            }
        }
        .padding(.vertical, 4)
        .frame(width: 262)
        .modulaGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous), interactive: false, specular: true)
        .shadow(color: .black.opacity(0.22), radius: 22, y: 10)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Post actions")
    }

    private func row(_ action: ModulaContextAction) -> some View {
        Button { onSelect(action) } label: {
            HStack(spacing: 12) {
                Image(systemName: action.systemImage ?? "ellipsis")
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: 22)
                Text(action.title)
                    .font(.system(.subheadline, design: app.appearance.fontDesign, weight: .medium))
                Spacer(minLength: 0)
            }
            .foregroundStyle(action.role == .destructive ? Color.red : Color.primary)
            .padding(.horizontal, 14)
            .frame(height: 42)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(action.resolvedAccessibilityLabel)
    }
}

/// "+" grid: every emoji maps onto one of the server's 8 reaction types. Searchable by name.
struct ReactionGridSheet: View {
    var onPick: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var query = ""

    private var results: [(String, String)] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !q.isEmpty else { return PostEmojiReaction.catalog }
        return PostEmojiReaction.catalog.filter { $0.0 == q || $0.1.contains(q) }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ModulaGlassSearchField(prompt: "Search reactions", text: $query)
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 4)
                ScrollView {
                    if results.isEmpty {
                        ContentUnavailableView.search(text: query)
                            .padding(.top, 40)
                    } else {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 6), spacing: 10) {
                            ForEach(results, id: \.0) { item in
                                Button {
                                    HapticEngine.shared.play(.reactionSelect)
                                    onPick(item.0)
                                } label: {
                                    Text(item.0)
                                        .font(.system(size: 32))
                                        .frame(width: 52, height: 52)
                                }
                                .buttonStyle(EmojiPressStyle())
                                .accessibilityLabel(item.1.split(separator: " ").first.map(String.init) ?? item.0)
                            }
                        }
                        .padding(16)
                        .animation(reduceMotion ? nil : .snappy, value: query)
                    }
                }
                .scrollDismissesKeyboard(.immediately)
            }
            .navigationTitle("Reactions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
        }
    }
}

/// One release / fling of an emoji reaction: particles burst from the picked emoji.
struct ReactionBurst: Identifiable, Equatable {
    let id = UUID()
    let emoji: String
    let origin: CGPoint
    var fling = false
}

private struct ReactionBurstView: View {
    let burst: ReactionBurst
    @State private var go = false
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

    var body: some View {
        if ModulaEffectGate.reduceMotion(systemReduceMotion) {
            calmBody
        } else {
            burstBody
        }
    }

    /// Roadmap #19: Reduce Motion keeps the confirmation (the chosen emoji appears and
    /// fades where it was picked) without particles, flinging, scaling or rotation.
    private var calmBody: some View {
        Text(burst.emoji)
            .font(.system(size: 40))
            .opacity(go ? 0 : 1)
            .position(burst.origin)
            .allowsHitTesting(false)
            .onAppear { withAnimation(.easeOut(duration: 0.6).delay(0.2)) { go = true } }
    }

    private var burstBody: some View {
        ZStack {
            if burst.fling {
                Text(burst.emoji)
                    .font(.system(size: 40))
                    .scaleEffect(go ? 1.9 : 1)
                    .rotationEffect(.degrees(go ? -16 : 0))
                    .offset(y: go ? -230 : 0)
                    .opacity(go ? 0 : 1)
            }
            ForEach(0..<12, id: \.self) { index in
                let angle = Double(index) / 12 * .pi * 2 + 0.3
                let radius: CGFloat = go ? CGFloat(52 + (index % 3) * 16) : 4
                Group {
                    if index.isMultiple(of: 2) {
                        Text(burst.emoji).font(.system(size: 13 + CGFloat(index % 3) * 4))
                    } else {
                        Circle()
                            .fill(index % 3 == 0 ? Color.yellow : Color(red: 1, green: 0.42, blue: 0.55))
                            .frame(width: 5, height: 5)
                    }
                }
                .offset(x: cos(angle) * radius, y: sin(angle) * radius - (go ? 18 : 0))
                .scaleEffect(go ? 0.55 : 1)
                .opacity(go ? 0 : 1)
            }
        }
        .position(burst.origin)
        .allowsHitTesting(false)
        .onAppear { withAnimation(.easeOut(duration: burst.fling ? 0.75 : 0.62)) { go = true } }
    }
}

extension ReactionKind {
    var emoji: String {
        switch self {
        case .like: "❤️"
        case .love: "😍"
        case .laugh: "😂"
        case .wow: "😮"
        case .support: "🙏"
        case .sad: "😢"
        case .angry: "😡"
        }
    }
}

extension SocialReaction {
    var emoji: String {
        switch self {
        case .like: "❤️"
        case .love: "😍"
        case .laugh: "😂"
        case .fire: "🔥"
        case .celebrate: "🎉"
        case .insightful: "💡"
        case .support: "🙏"
        case .curious: "😮"
        }
    }
}

private struct EmojiPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 1.5 : 1)
            .background(Circle().fill(Color.primary.opacity(configuration.isPressed ? 0.1 : 0)))
            .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

/// Music / audio post: artwork, now-playing chip and an expand button for the full player.
struct ImmersiveMusicPlayer: View {
    let attachment: ModulaAttachment
    var onExpand: () -> Void
    var embedded = false
    /// Where the audio came from, recorded with its download.
    var shareGate: ShareGate = .blocked
    @State private var audio = ModulaAudioPlayerState()
    @State private var download = AttachmentDownloadModel()
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let accent = app.appearance.liveAccent
        HStack(spacing: 12) {
            ZStack {
                LinearGradient(colors: [accent, accent.mix(with: .purple, by: 0.5), .pink], startPoint: .topLeading, endPoint: .bottomTrailing)
                if let url = attachment.bestPreviewURL {
                    ModulaRemoteImage(url: url, cacheKey: "attachment:\(attachment.id):artwork", maximumPixelSize: 400) { phase in
                        if case .success(let image) = phase { Image(uiImage: image).resizable().scaledToFill() }
                        else { Image(systemName: "music.note").font(.title).foregroundStyle(.white) }
                    }
                } else {
                    Image(systemName: "music.note").font(.title).foregroundStyle(.white)
                }
            }
            .frame(width: 64, height: 64)
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .shadow(color: accent.opacity(0.35), radius: 8, y: 3)

            VStack(alignment: .leading, spacing: 4) {
                if audio.isPlaying {
                    HStack(spacing: 5) {
                        NowPlayingBars(animated: !reduceMotion)
                        Text("Now playing")
                            .font(.system(size: 10, weight: .bold, design: app.appearance.fontDesign))
                            .textCase(.uppercase)
                    }
                    .foregroundStyle(accent)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .modulaGlass(in: Capsule(), interactive: false, tint: accent)
                }
                Text(attachment.metadata.title ?? attachment.displayName)
                    .font(.system(.subheadline, design: app.appearance.fontDesign, weight: .semibold))
                    .lineLimit(1)
                Text(attachment.metadata.creator ?? "Audio")
                    .font(.system(.caption, design: app.appearance.fontDesign))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                // Round 12 speed: fraction shape instead of a GeometryReader in the feed row.
                Capsule().fill(Color.primary.opacity(0.12))
                    .overlay { ModulaFractionFill(fraction: audio.progress, cornerRadius: 2, minimumWidth: 4).fill(accent) }
                    .frame(height: 4)
                .accessibilityHidden(true)
            }
            Spacer(minLength: 0)
            Button {
                if let url = playableURL { audio.attach(url: url); audio.toggle() }
            } label: {
                Image(systemName: audio.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 18, weight: .bold))
                    .frame(width: 44, height: 44)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.plain)
            .modulaPrimaryCTA(in: Circle())
            .disabled(playableURL == nil)
            .accessibilityLabel(audio.isPlaying ? "Pause" : "Play")
            Button(action: onExpand) {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 36, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Open full player")
        }
        .padding(embedded ? 8 : 10)
        .background(
            Color.primary.opacity(embedded ? 0.04 : 0.045),
            in: RoundedRectangle(cornerRadius: embedded ? 12 : 18, style: .continuous)
        )
        .onDisappear { audio.release() }
        .task(id: attachment.id) {
            download.prepare(attachment, downloadsRemote: true, shareGate: shareGate, manager: app.attachmentDownloads)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(attachment.accessibilityLabel)
    }

    private var playableURL: URL? {
        if case .downloaded(let url) = download.state { return url }
        return attachment.localFileURL
    }
}

private struct NowPlayingBars: View {
    var animated: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 20, paused: !animated)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(alignment: .bottom, spacing: 1.5) {
                ForEach(0..<3, id: \.self) { index in
                    Capsule()
                        .frame(width: 2.5, height: animated ? 4 + 6 * abs(sin(t * 5 + Double(index) * 1.3)) : 8)
                }
            }
            .frame(height: 10, alignment: .bottom)
        }
        .accessibilityHidden(true)
    }
}

extension Color {
    /// "#RRGGBB" / "RRGGBB" glow colours from the API.
    init?(immersiveHex hex: String) {
        var value = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("#") { value.removeFirst() }
        guard value.count == 6, let rgb = UInt32(value, radix: 16) else { return nil }
        self.init(red: Double((rgb >> 16) & 0xFF) / 255, green: Double((rgb >> 8) & 0xFF) / 255, blue: Double(rgb & 0xFF) / 255)
    }
}

/// Thin progress bar + elapsed/total time for immersive video (sits left of the action rail).
/// Drag to scrub; long-press the time label to cycle 1× / 1.5× / 2×.
struct ImmersiveVideoProgress: View {
    let controller: ModulaVideoPlaybackController
    @State private var scrubbing = false
    @State private var scrubProgress: Double = 0
    @State private var rateFlash: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 8) {
            Text(rateFlash ?? label)
                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white.opacity(0.92))
                .fixedSize()
                .contentTransition(.opacity)
                .onLongPressGesture(minimumDuration: 0.35) {
                    PostMenuCenter.shared.suppressLongPressUntil = Date().addingTimeInterval(1)
                    let rate = controller.cycleRate()
                    let label = rate == 1 ? "1×" : (rate == 1.5 ? "1.5×" : "2×")
                    rateFlash = label
                    HapticEngine.shared.play(.confirmation)
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(900))
                        if rateFlash == label { rateFlash = nil }
                    }
                }
                .accessibilityLabel("Playback speed \(controller.rate == 1 ? "1x" : controller.rate == 1.5 ? "1.5x" : "2x"). Long-press to change.")
            GeometryReader { geo in
                let shown = scrubbing ? scrubProgress : controller.progress
                Capsule().fill(.white.opacity(0.28))
                    .overlay(alignment: .leading) {
                        Capsule().fill(.white).frame(width: max(2, geo.size.width * shown))
                    }
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                let fraction = min(max(value.location.x / max(geo.size.width, 1), 0), 1)
                                PostMenuCenter.shared.suppressLongPressUntil = Date().addingTimeInterval(0.8)
                                if !scrubbing {
                                    scrubbing = true
                                    HapticEngine.shared.play(.selection)
                                }
                                scrubProgress = fraction
                                controller.scrub(to: fraction)
                            }
                            .onEnded { value in
                                let fraction = min(max(value.location.x / max(geo.size.width, 1), 0), 1)
                                controller.seek(to: fraction)
                                scrubbing = false
                                HapticEngine.shared.play(.lightImpact)
                            }
                    )
            }
            .frame(height: scrubbing ? 8 : 3)
            .animation(reduceMotion ? nil : .snappy(duration: 0.15), value: scrubbing)
            .accessibilityElement()
            .accessibilityLabel("Video progress")
            .accessibilityValue("\(Int((scrubbing ? scrubProgress : controller.progress) * 100)) percent")
            .accessibilityAdjustableAction { direction in
                let step = 0.05
                let next = controller.progress + (direction == .increment ? step : -step)
                controller.seek(to: next)
            }
            Button {
                controller.toggleMute()
                HapticEngine.shared.play(.selection)
            } label: {
                Image(systemName: controller.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(controller.isMuted ? "Unmute video" : "Mute video")
        }
        .padding(.leading, 14)
        .padding(.trailing, 66)
        .padding(.bottom, 2)
    }

    private var label: String {
        let total = controller.duration
        let elapsed = total * (scrubbing ? scrubProgress : controller.progress)
        return "\(Self.clock(elapsed)) / \(Self.clock(total))"
    }

    private static func clock(_ seconds: TimeInterval) -> String {
        let value = max(0, Int(seconds.rounded()))
        return String(format: "%d:%02d", value / 60, value % 60)
    }
}

// MARK: - Missing media

extension ModulaAttachment {
    /// Nothing to show and nothing still on its way: no local/remote/preview URL, or the backend
    /// reported the upload as failed, expired or rejected. Uploads still processing are not missing.
    var isMissingMedia: Bool {
        if !isAvailable { return true }
        switch resolvedRemoteState {
        case .failed, .expired, .rejected: return true
        default: return false
        }
    }
}

/// Stage for a media post whose media can't be shown. Soft glass card with the media kind's
/// symbol and a plain explanation; no fake retry (there is nothing to re-request).
/// Decorative gradient flattens under Reduce Transparency.
struct MediaUnavailableStage: View {
    let kind: AttachmentKind
    var count: Int = 1
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        ZStack {
            LinearGradient(
                colors: reduceTransparency
                    ? [Color(uiColor: .secondarySystemBackground), Color(uiColor: .secondarySystemBackground)]
                    : [ModulaBrandPalette.lavenderDeep.opacity(0.45), Color(uiColor: .secondarySystemBackground)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            VStack(spacing: ModulaSpacing.xs) {
                Image(systemName: symbol)
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: ModulaLayout.minimumTouch, height: ModulaLayout.minimumTouch)
                    .modulaGlass(in: Circle(), interactive: false)
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                Text("It may have been removed or failed to upload.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, ModulaLayout.contentInset)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("post.media.unavailable")
    }

    private var symbol: String {
        switch kind {
        case .video: "video.slash"
        case .audio: "speaker.slash"
        case .pdf, .document: "doc.badge.ellipsis"
        default: "photo.badge.exclamationmark"
        }
    }

    private var title: String {
        let noun: String
        switch kind {
        case .video: noun = count > 1 ? "Videos" : "Video"
        case .audio: noun = "Audio"
        case .pdf, .document: noun = count > 1 ? "Files" : "File"
        default: noun = count > 1 ? "Photos" : "Photo"
        }
        return "\(noun) unavailable"
    }
}



/// Everything outside a rounded rect (even-odd). Used to keep only a shape's outer shadow.
struct ModulaOutsideRoundedRect: Shape {
    var radius: CGFloat
    func path(in rect: CGRect) -> Path {
        var path = Path(rect.insetBy(dx: -60, dy: -60))
        path.addRoundedRect(in: rect, cornerSize: CGSize(width: radius, height: radius), style: .continuous)
        return path
    }
}


extension EnvironmentValues {
    /// Global Y of the bottom edge of the current screen's top chrome (navigation bar incl. the
    /// safe area). 0 = unknown. Set by scrolling feeds so floating card chrome can stay below it.
    @Entry var modulaTopChromeBottom: CGFloat = 0
}


/// Round 62: where the reaction picker sits: centred over the heart, just above it, clamped so
/// the whole pill stays inside the card (and below its top edge).
enum ImmersiveReactionPlacement {
    static let gap: CGFloat = 8
    static let margin: CGFloat = 8

    static func center(heart: CGRect, barSize: CGSize, container: CGSize) -> CGPoint {
        let size = barSize == .zero
            ? CGSize(width: CGFloat(PostEmojiReaction.quick.count + 1) * 44 + 12, height: ModulaReactionPicker.height)
            : barSize
        let half = size.width / 2
        let anchor = heart == .zero ? CGRect(x: container.width / 2, y: container.height - 44, width: 0, height: 44) : heart
        let x = min(max(anchor.midX, half + margin), max(half + margin, container.width - half - margin))
        let y = max(size.height / 2 + margin, anchor.minY - gap - size.height / 2)
        return CGPoint(x: x, y: y)
    }
}
