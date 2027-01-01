import SwiftUI

struct PostCard: View {
    let post: SocialPost
    var showsCompactAuthor: Bool = false
    var showsActionRail: Bool = false
    /// Resolved by a host that already proved the standing (the
    /// identity screen). Nil -- every other host -- resolves from
    /// the one real source instead of defaulting to a stranger:
    /// the old non-optional `false` killed the rail's fallback for
    /// any caller that omitted it.
    var ownership: PostOwnership? = nil
    var onOpenPost: () -> Void
    var onOpenAuthor: () -> Void
    var onLike: () -> Void
    var onComment: () -> Void
    var onRepost: () -> Void
    var onSave: () -> Void
    var onShare: (() -> Void)? = nil
    var onMore: (() -> Void)? = nil
    var onContextAction: ((ModulaContextAction) -> Void)? = nil
    var onOpenMedia: (@MainActor (SocialPostMedia) -> Void)? = nil
    var onOpenModule: (@MainActor (SocialPostModule) -> Void)? = nil
    var onReactLongPress: (() -> Void)? = nil
    var videoCoordinator: FeedVideoCoordinator? = nil
    /// `.immersive` = Home feed media-first card (see ImmersivePostCard).
    var style: PostCardStyle = .standard

    @Environment(AppEnvironment.self) private var app
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.trailingInteractionInset) private var trailingInteractionInset
    /// Reference box: updated on scroll without invalidating the card's body.
    @State private var frameBox = ModulaFrameBox()
    @State private var heartBurst = 0
    /// P12: the article reader for this card's post, when it carries one.
    @State private var articleReader: SocialPost? = nil

    private var resolved: SocialPost {
        app.posts.resolved(post)
    }

    private var resolvedOwnership: PostOwnership {
        ownership ?? app.postOwnership(for: resolved)
    }

    var body: some View {
        if style == .immersive {
            ImmersivePostCard(
                post: resolved,
                ownership: resolvedOwnership,
                onOpenPost: onOpenPost,
                onOpenAuthor: onOpenAuthor,
                onLike: onLike,
                onComment: onComment,
                onRepost: onRepost,
                onSave: onSave,
                onShare: onShare,
                onContextAction: onContextAction,
                onOpenMedia: onOpenMedia,
                onOpenModule: onOpenModule,
                videoCoordinator: videoCoordinator
            )
        } else {
            standardBody
        }
    }

    @ViewBuilder
    private var standardBody: some View {
        let post = resolved
        let canonical = ModulaPostMapper.map(post)
        let layout = ModulaPostLayoutPolicy.resolve(canonical)
        let media = post.media.first
        let ratio = media?.aspectRatio.map { Double($0) } ?? media.flatMap { item -> Double? in
            guard let width = item.width, let height = item.height, height > 0 else { return nil }
            return Double(width) / Double(height)
        }
        let usesRail = showsActionRail && layout.prefersActionRail && !dynamicTypeSize.isAccessibilitySize
            && ModulaPostLayoutPolicy.canOverlayActionRail(aspectRatio: ratio)
        let feedScale = app.appearance.density.spacingScale * PostPresentationPreferences.shared.feedCardDensity.standardSpacingMultiplier
        VStack(alignment: .leading, spacing: 10 * feedScale) {
            ZStack(alignment: .trailing) {
                VStack(alignment: .leading, spacing: 10 * feedScale) {
                    PostHeader(
                        post: post,
                        showsCompactAuthor: showsCompactAuthor,
                        onOpenAuthor: onOpenAuthor,
                        onMore: onMore,
                        menuActions: onContextAction == nil ? [] : menuActions(for: post),
                        onSelectAction: onContextAction,
                        makeMenuRequest: { menuRequest(for: post, anchor: $0) }
                    )

                    if !post.hasMedia { postBody(post) }

                    PostCanonicalContent(
                        source: post,
                        videoCoordinator: videoCoordinator,
                        onOpenAttachment: { attachment in
                            if let media = post.media.first(where: { $0.id == attachment.id }) {
                                onOpenMedia?(media)
                            }
                        },
                        onOpenModule: onOpenModule
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    // Settings → Gestures → "Double-tap to like". Simultaneous so single taps
                    // (video play/pause, open media) are never delayed.
                    .simultaneousGesture(TapGesture(count: 2).onEnded {
                        guard ModulaPreferences.doubleTapToLike, post.hasMedia else { return }
                        if !post.liked { onLike() }
                        guard !app.actingActor.isActingAsNonPrimary else { return }
                        HapticEngine.shared.play(.lightImpact)
                        heartBurst += 1
                    })
                    .overlay {
                        DoubleTapHeartBurst(trigger: heartBurst)
                    }
                }
                .postMenuLongPress { menuRequest(for: post, anchor: $0) }

                if usesRail {
                    PostActionRail(
                        post: post,
                        onLike: onLike,
                        onComment: onComment,
                        onSave: onSave,
                        onShare: { onShare?() ?? onRepost() },
                        onReactLongPress: onReactLongPress,
                        onContextAction: onContextAction,
                        ownership: resolvedOwnership
                    )
                    .padding(.trailing, 8)
                }
            }

            if post.hasMedia { postBody(post) }

            if !usesRail {
                PostActions(
                    post: post,
                    onLike: onLike,
                    onComment: onComment,
                    onRepost: onRepost,
                    onSave: onSave,
                    onReactLongPress: onReactLongPress
                )
                // Slim comment affordance only with the horizontal action system (never with the rail).
                PostCommentPrompt(post: post, onComment: onComment)
            }
        }
        .padding(.vertical, 12 * app.appearance.density.spacingScale)
        .padding(.trailing, trailingInteractionInset > 0 && showsActionRail ? 4 : 0)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(post.voiceOverSummary)
        .accessibilityIdentifier("home.post.\(post.id)")
        .accessibilityAction(named: "React", onLike)
        .accessibilityAction(named: "Comment", onComment)
        .accessibilityAction(named: "Save", onSave)
        .accessibilityAction(named: "Share") { onShare?() ?? onRepost() }
        .accessibilityAction(named: "Open Author", onOpenAuthor)
        .accessibilityActions {
            // Expose every real menu action to VoiceOver instead of a single
            // "More Actions" entry that only played a haptic.
            if let onContextAction {
                ForEach(menuActions(for: post).filter(\.isInteractive)) { action in
                    Button(action.resolvedAccessibilityLabel) { onContextAction(action) }
                }
            }
        }
        // Preview/options live on post chrome; the like control owns reaction long-press.
        // Links in this post open in the Modula browser; the post itself becomes its drawer.
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frameBox.frame = $0 }
        // Tap tracker: records the finger's touch point (global) so a link tap
        // can morph out of the actual link. UIKit simultaneous, never a
        // SwiftUI DragGesture -- see ImmersivePostCard (2026-12-13 P0).
        .gesture(ModulaSimultaneousDrag(onChanged: { value in
            frameBox.tapPoint = value.location
            frameBox.tapDate = Date()
        }))
        .environment(\.modulaLinkSource, linkSource(for: post))
        .environment(\.openURL, OpenURLAction { url in
            if let route = PostTextLinks.route(for: url) {
                app.navigation.push(route)
                return .handled
            }
            return ModulaLinkRouter.handle(url, source: linkSource(for: post))
        })
        .fullScreenCover(item: $articleReader) { post in
            if let article = post.article {
                ArticleReaderView(post: post, article: article)
            }
        }
    }

    private func linkSource(for post: SocialPost) -> ModulaBrowserSource {
        var source = ModulaBrowserSource(post: post, onLike: onLike, onComment: onComment, onRepost: onRepost, onSave: onSave, onShare: onShare, originFrame: frameBox.frame, frameBox: frameBox)
        source.linkFrame = frameBox.linkRect()
        return source
    }

    private func menuRequest(for post: SocialPost, anchor: CGRect) -> PostMenuRequest {
        PostMenuRequest(
            post: post,
            ownership: resolvedOwnership,
            anchor: anchor,
            hooks: PostMenuHooks(
                onSave: onSave,
                onShare: { onShare?() ?? onRepost() },
                onContextAction: onContextAction
            )
        )
    }

    private func menuActions(for post: SocialPost) -> [ModulaContextAction] {
        PostContextActions.menu(
            ownership: resolvedOwnership,
            saved: post.saved,
            capabilities: app.postActions.capabilities
        )
    }

    /// The body is tappable to open the post, but is *not* wrapped in a
    /// Button so inline links and "Show more" keep their own hit testing.
    @ViewBuilder
    private func postBody(_ post: SocialPost) -> some View {
        if post.article != nil {
            // P12: long-form posts render as an article card that opens the reader.
            ArticleCard(post: post) { articleReader = post }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAction(named: "Open Article") { articleReader = post }
        } else if post.text?.isEmpty == false {
            PostBody(post: post)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture(perform: onOpenPost)
                .accessibilityElement(children: .contain)
                .accessibilityAction(named: "Open Post", onOpenPost)
                .accessibilityHint("Opens the full post")
                .accessibilityIdentifier("post.open.\(post.id)")
        }
    }
}

struct PostHeader: View {
    let post: SocialPost
    var showsCompactAuthor: Bool = false
    var onOpenAuthor: () -> Void
    var onMore: (() -> Void)? = nil
    /// When provided, the "…" control is a native Menu of these actions.
    var menuActions: [ModulaContextAction] = []
    var onSelectAction: ((ModulaContextAction) -> Void)? = nil
    /// When set, "…" opens the Liquid Glass post menu (tap, or press and drag onto an item).
    var makeMenuRequest: ((CGRect) -> PostMenuRequest)? = nil

    var body: some View {
        if showsCompactAuthor {
            // Compact (profile) header: time on the leading edge, menu trailing. The
            // menu stays accessible (the whole row used to be hidden from VoiceOver).
            HStack(spacing: 6) {
                Text(ActivityRelativeTime.string(from: post.createdAt))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .help(ModulaPostDateText.complete(post.createdAt))
                    .accessibilityLabel(ModulaPostDateText.posted(post.createdAt))
                if post.isEdited {
                    Text("· Edited")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
                Spacer(minLength: 0)
                moreButton
            }
        } else {
            HStack(spacing: 10) {
                if let author = post.author {
                    // #675 B1: avatar, name and affiliation are sibling
                    // controls, never Buttons nested in an author Button.
                    // The avatar is hidden from VoiceOver so there is one
                    // author stop (the name, carrying handle, time and
                    // the Page marker); the badge is last, so its 44 pt
                    // hit width pushes nothing.
                    Button(action: onOpenAuthor) {
                        ModulaAvatar(initials: author.initials, url: author.avatarURL, size: 40)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 4) {
                            Button(action: onOpenAuthor) {
                                Text(author.displayName)
                                    .font(.subheadline.weight(.semibold))
                                    .lineLimit(2)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(author.displayName), \(headerContext(author: author))\(author.page == nil ? "" : ", Page")")
                            .accessibilityHint("Opens profile")
                            .accessibilityIdentifier("home.author.\(author.id)")
                            if author.page != nil {
                                // §5: a page is never mistaken for a
                                // person — the kind marker comes only
                                // from the DTO page block. Spoken as
                                // part of the author stop above.
                                Text("Page")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Color.primary.opacity(0.06), in: Capsule())
                                    .accessibilityHidden(true)
                            }
                            // Company Pages §2.4: the affiliation badge
                            // in the byline, only from the author DTO's
                            // affiliations.
                            AffiliationBylineBadge(affiliations: author.affiliations, size: 15)
                        }
                        Text(headerContext(author: author))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                            .accessibilityHidden(true)
                    }
                } else {
                    Button(action: onOpenAuthor) {
                        ModulaWordmark(height: 15)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Author")
                    .accessibilityHint("Opens profile")
                    .accessibilityIdentifier("home.author.unknown")
                }

                Spacer(minLength: 8)
                moreButton
            }
        }
    }

    private func headerContext(author: SocialAuthor) -> String {
        let origin = "@\(author.handle)"
        let time = ActivityRelativeTime.string(from: post.createdAt)
        return post.isEdited ? "\(origin) · \(time) · Edited" : "\(origin) · \(time)"
    }

    @ViewBuilder
    private var moreButton: some View {
        if let makeMenuRequest {
            PostMenuButton(makeRequest: makeMenuRequest) {
                Image(systemName: "ellipsis")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: PostGestureThresholds.minimumHitTarget, height: PostGestureThresholds.minimumHitTarget)
            }
            .accessibilityIdentifier("post.more.\(post.id)")
        } else if let onMore {
            Button(action: onMore) {
                Image(systemName: "ellipsis")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: PostGestureThresholds.minimumHitTarget, height: PostGestureThresholds.minimumHitTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("More")
            .accessibilityIdentifier("post.more.\(post.id)")
        }
    }
}

private struct PostCommentPrompt: View {
    let post: SocialPost
    let onComment: () -> Void
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        Button(action: onComment) {
            HStack(spacing: 9) {
                if let acting = app.actingActor.actingProfile {
                    // Company Pages §3.2: the comment field carries the
                    // acting identity's image — nothing is ever posted
                    // under an identity the UI isn't showing.
                    ModulaAvatar(initials: acting.initials, url: acting.avatarURL, size: 28, name: acting.displayName)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                } else if let profile = app.profile.ownProfile {
                    ModulaAvatar(initials: profile.initials, url: profile.avatarURL, size: 28)
                } else {
                    Image(systemName: "person.crop.circle")
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                }
                Text(post.replyCount > 0 ? "Join the conversation…" : "Add a comment…")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Image(systemName: "chevron.up")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 4)
            .frame(minHeight: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Add a comment")
        .accessibilityHint("Opens comments")
        .accessibilityIdentifier("post.comment.prompt.\(post.id)")
    }
}

struct PostBody: View {
    let post: SocialPost
    var allowsCollapse = true
    /// Opened writing: short text is set large, because on a text post
    /// the writing is the picture. A caption under a picture stays at
    /// reading size, the caption-size preference still wins, and long
    /// writing is never display text.
    var detailDisplayText = false
    /// The opened post renders the note, poll and quote as its own
    /// plan slot, so its text must not carry a second copy.
    var includesExtras = true
    /// False once the menu's explicit translation block is on screen,
    /// so one post never carries two translation controls.
    var includesInlineTranslation = true
    @State private var localExpanded = false
    @State private var localSpoilerRevealed = false
    /// Hoisted above the swipe's conditional where a swipe modifier
    /// stands there: the warp mounting remounts the card, and an
    /// expanded post must not collapse under the finger, nor a
    /// revealed spoiler close (see `PostCardSwipeState`).
    @Environment(\.modulaPostCardSwipeState) private var swipeState
    private var expanded: Bool {
        get { swipeState?.bodyExpanded(for: post.id) ?? localExpanded }
        nonmutating set {
            if let swipeState { swipeState.bodyExpandedByPost[post.id] = newValue }
            else { localExpanded = newValue }
        }
    }
    private var spoilerRevealed: Binding<Bool> {
        Binding(
            get: { swipeState?.spoilerRevealed(for: post.id) ?? localSpoilerRevealed },
            set: {
                if let swipeState { swipeState.spoilerRevealedByPost[post.id] = $0 }
                else { localSpoilerRevealed = $0 }
            })
    }
    @Environment(\.modulaLinkSource) private var linkSource
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion


    var body: some View {
        if includesExtras,
           post.poll != nil || post.quoted != nil || post.communityNote?.isShown == true {
            // Round 11: poll results / voting and the quoted post sit under the text.
            // A shown community note is moderation context, not an
            // optional extra that needs a poll or quote to appear.
            VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                textBody
                PostExtras(post: post)
            }
        } else {
            textBody
        }
    }

    @ViewBuilder private var textBody: some View {
        if let text = post.text, !text.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                // Rich markup (<mark>, **bold**, links…) like comments, never raw tags.
                Text(ModulaRichText.attributed(displayedText(text), revealSpoilers: false))
                    .font(bodyFont)
                    .foregroundStyle(.primary)
                    .lineSpacing(captionSize.lineSpacing)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityLabel(ModulaRichText.plainText(text))
                    // Round 16: the collapsed tail fades out (Show more brings it back).
                    .postCollapsedFade(allowsCollapse && !expanded && text.count > collapseThreshold)
                    .tint(.primary)
                    .environment(\.openURL, OpenURLAction { url in
                        if let route = PostTextLinks.route(for: url) {
                            app.navigation.push(route)
                            return .handled
                        }
                        return ModulaLinkRouter.handle(url, source: linkSourceResolvingTap())
                    })
                    // Speed (preconnect): the tappable raw URLs in this text
                    // have no card when the post has media (and no preview
                    // when it has no structured link), so no preload ever
                    // fires for them — preconnect to each link's host
                    // (DNS + TLS, no fetch) while the post is on screen.
                    // The card's own trigger fires for the same URL on
                    // no-media posts; the manager dedupes by host. The scan
                    // runs once per appearance, not per render.
                    .task(id: text) {
                        for url in ModulaLinkDetector.webURLs(in: ModulaRichText.redactingHiddenContent(in: text)) {
                            ModulaBrowserPreconnect.request(url)
                        }
                    }
                    .onDisappear {
                        for url in ModulaLinkDetector.webURLs(in: ModulaRichText.redactingHiddenContent(in: text)) {
                            ModulaBrowserPreconnect.cancel(for: url)
                        }
                    }
                // Rich preview for the first web link when the post has no structured link card.
                if post.link == nil, !post.hasMedia, let url = ModulaLinkDetector.firstWebURL(in: ModulaRichText.redactingHiddenContent(in: text)) {
                    ModulaRichLinkCard(url: url, shareGate: .post(post.id))
                        .environment(\.openURL, OpenURLAction { ModulaLinkRouter.handle($0, source: linkSourceResolvingTap()) })
                }
                if allowsCollapse && text.count > collapseThreshold {
                    HStack(spacing: ModulaSpacing.xs) {
                        Button(expanded ? "Show less" : "Show more") {
                            withAnimation(ModulaMotion.animation(.reveal, personality: app.appearance.motion, reduceMotion: reduceMotion)) {
                                expanded = !expanded
                            }
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .accessibilityLabel(expanded ? "Show less" : "Show more")
                        // Round 13: how long the whole post takes to read, while it's collapsed.
                        if !expanded, let reading = PostReadingTime.label(for: text) {
                            Text(reading)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize()
                                .accessibilityIdentifier("post.readingTime")
                        }
                    }
                }
                // Find 445: a post spoiler used to be a placeholder for
                // good -- comments could reveal theirs, posts could not.
                // The redacted text above stays as written; the hidden
                // runs alone sit under the peel card, drawn only once
                // somebody asks, with Reveal and Hide as one tap control.
                let hidden = PostSpoilerSegments.segments(in: text)
                if !hidden.isEmpty {
                    ModulaPeelRevealCard(title: "Hidden content", revealed: spoilerRevealed) {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(hidden.enumerated()), id: \.offset) { _, segment in
                                Text(ModulaRichText.attributed(segment, revealSpoilers: true))
                                    .font(bodyFont)
                                    .foregroundStyle(.primary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                    .accessibilityIdentifier("post.spoiler")
                }
                if includesInlineTranslation {
                    PostTranslationControl(text: ModulaRichText.plainText(text))
                }
            }
        }
    }

    /// The environment source is built at render, before the tap — resolve the
    /// tapped link's rect now, at tap time, so the browser grows out of the link.
    private func linkSourceResolvingTap() -> ModulaBrowserSource? {
        guard var source = linkSource else { return nil }
        if let rect = source.frameBox?.linkRect() { source.linkFrame = rect }
        return source
    }

    /// Settings → Personalisation → Captions.
    private var captionSize: ModulaPreferences.CaptionSize { ModulaPreferences.captionSize }
    private var collapseThreshold: Int {
        switch captionSize {
        case .compact: 180
        case .standard: 280
        case .comfortable: 420
        }
    }

    private func displayedText(_ text: String) -> String {
        guard allowsCollapse, !expanded, text.count > collapseThreshold else { return text }
        // Find 253a: cut the redacted source, never the raw text. Cutting
        // the raw text could remove a spoiler's closing marker and leave
        // the hidden words as ordinary, readable text.
        let safe = ModulaRichText.redactingHiddenContent(in: text)
        guard safe.count > collapseThreshold else { return safe }
        let index = safe.index(safe.startIndex, offsetBy: collapseThreshold)
        return String(safe[..<index]) + "…"
    }

    private var bodyFont: Font {
        if detailDisplayText, captionSize != .compact,
           PostDetailLayoutPolicy.usesDisplayText(characterCount: post.text?.count ?? 0) {
            return .system(.title3, design: app.appearance.fontDesign, weight: .regular)
        }
        return .system(captionSize == .compact ? .subheadline : .body, design: app.appearance.fontDesign)
    }
}

/// Interactive social text uses canonical Search/Profile routes, not a new feed.
enum PostTextLinks {
    // Compiled once: building an NSDataDetector/NSRegularExpression per call ran on every
    // post/comment body evaluation while scrolling. Both are safe to share across threads.
    private static let tokenRegex = try? NSRegularExpression(pattern: #"(?<![\p{L}\p{N}_/@])(?:#[\p{L}\p{N}_]{1,64}|@[\p{L}\p{N}_]+(?:\.[\p{L}\p{N}_]+)*)"#)
    private static let linkDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
    private final class Box { let value: AttributedString; init(_ v: AttributedString) { value = v } }
    nonisolated(unsafe) private static let cache: NSCache<NSString, Box> = { let c = NSCache<NSString, Box>(); c.countLimit = 600; return c }()

    static func attributed(_ text: String) -> AttributedString {
        if let hit = cache.object(forKey: text as NSString) { return hit.value }
        let value = build(text)
        cache.setObject(Box(value), forKey: text as NSString)
        return value
    }

    private static func build(_ text: String) -> AttributedString {
        guard let regex = tokenRegex else {
            return AttributedString(text)
        }
        var result = AttributedString()
        var cursor = text.startIndex
        let whole = NSRange(text.startIndex..., in: text)
        // Web links (opened in the Modula browser) plus #hashtags and @mentions.
        var tokens: [(Range<String.Index>, URL?)] = []
        if let detector = linkDetector {
            for match in detector.matches(in: text, range: whole) {
                guard let range = Range(match.range, in: text), let url = match.url,
                      ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { continue }
                tokens.append((range, url))
            }
        }
        for match in regex.matches(in: text, range: whole) {
            guard let range = Range(match.range, in: text),
                  !tokens.contains(where: { $0.0.overlaps(range) }) else { continue }
            tokens.append((range, nil))
        }
        for (range, webURL) in tokens.sorted(by: { $0.0.lowerBound < $1.0.lowerBound }) {
            guard range.lowerBound >= cursor else { continue }
            result.append(AttributedString(String(text[cursor..<range.lowerBound])))
            var token = AttributedString(String(text[range]))
            if let webURL {
                token.link = webURL
            } else {
                var url = URLComponents()
                url.scheme = "modula"
                url.host = text[range].first == "#" ? "hashtag" : "mention"
                url.queryItems = [URLQueryItem(name: "value", value: String(text[range].dropFirst()))]
                token.link = url.url
            }
            result.append(token)
            cursor = range.upperBound
        }
        result.append(AttributedString(String(text[cursor...])))
        return result
    }

    static func route(for url: URL) -> AppRoute? {
        guard url.scheme == "modula",
              let value = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "value" })?.value,
              !value.isEmpty else { return nil }
        switch url.host {
        case "hashtag": return .hashtag(value)  // P10 — hashtag taps open the timeline.
        case "mention": return .profile(value, .overview)
        default: return nil
        }
    }
}

struct PostModuleChip: View {
    let module: SocialPostModule
    var onOpen: (() -> Void)?
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        Button {
            onOpen?()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "shippingbox.fill")
                VStack(alignment: .leading, spacing: 1) {
                    Text(module.name ?? module.id)
                        .font(.caption.weight(.semibold))
                    if let publisher = module.publisher {
                        Text(publisher)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .foregroundStyle(app.appearance.liveAccent)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(app.appearance.liveAccent.opacity(0.12), in: RoundedRectangle(cornerRadius: ModulaRadius.small, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Module \(module.name ?? module.id)")
        .accessibilityHint("Opens Product Hub")
    }
}

struct PostActions: View {
    let post: SocialPost
    var onLike: () -> Void
    var onComment: () -> Void
    var onRepost: () -> Void
    var onSave: () -> Void
    var onReactLongPress: (() -> Void)? = nil
    var onShare: (() -> Void)? = nil
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiateWithoutColor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showsReactionPicker = false
    /// Round 33: bumps when the post turns liked, firing the heart burst.
    @State private var likeBurst = 0

    var body: some View {
        HStack(spacing: 4) {
            likeControl
            actionButton(
                title: "Comment",
                symbol: "bubble.right",
                count: post.replyCount,
                active: false,
                filled: false,
                action: onComment
            )
            .accessibilityIdentifier("home.action.comment.\(post.id)")
            actionButton(
                title: "Repost",
                symbol: "arrow.2.squarepath",
                count: post.repostCount,
                active: post.reposted,
                filled: post.reposted,
                action: onRepost
            )
            .accessibilityIdentifier("home.action.repost.\(post.id)")
            .accessibilityHint(app.actingActor.engagementPauseHint(.repost) ?? "")
            Spacer(minLength: 0)
            Button(action: onSave) {
                Image(systemName: post.saved ? "bookmark.fill" : "bookmark")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(post.saved ? app.appearance.liveAccent : .secondary)
                    .contentTransition(ModulaEffectGate.reduceMotion(reduceMotion) ? .identity : .symbolEffect(.replace))
                    .symbolEffect(.bounce, value: ModulaEffectGate.reduceMotion(reduceMotion) ? false : post.saved)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(post.saved ? "Unsave" : "Save")
            .accessibilityIdentifier("home.action.save.\(post.id)")
            if let onShare {
                Button(action: onShare) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Share post")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Post actions")
        .postReactionPickerPresented(showsReactionPicker)
        .overlay(alignment: .topLeading) {
            if showsReactionPicker {
                // The picker used to latch the whole feed's scroll lock with
                // no way out: the overlay had no tap-outside dismiss, and
                // with scrolling disabled the row could never scroll
                // off-screen to unmount and reset. A transparent full-screen
                // scrim behind the picker closes it on any tap outside (same
                // pattern as ReelViewer's reactionLayer). The picker itself
                // stays above the scrim, so picks still land on it.
                GeometryReader { geo in
                    let origin = geo.frame(in: .global).origin
                    let screenSize = UIScreen.main.bounds.size
                    ZStack(alignment: .topLeading) {
                        Color.black.opacity(0.001)
                            .contentShape(Rectangle())
                            .onTapGesture { showsReactionPicker = false }
                            .accessibilityHidden(true)
                            .frame(width: screenSize.width, height: screenSize.height)
                            .offset(x: -origin.x, y: -origin.y)
                        PostReactionPicker(
                            current: post.viewerReaction ?? (post.liked ? .like : nil),
                            multiEnabled: app.postActions.capabilities.multiReactions,
                            postID: post.id,
                            onSelect: { reaction in
                                showsReactionPicker = false
                                Task { await app.postActions.setReaction(post, reaction: reaction) }
                            },
                            onCancel: { showsReactionPicker = false }
                        )
                        .offset(y: -56)
                        .zIndex(2)
                    }
                }
            }
        }
    }

    private var likeControl: some View {
        actionButton(
            title: post.viewerReaction?.accessibilityName ?? "Like",
            symbol: likeSymbol,
            count: max(post.reactionCount, post.likeCount),
            active: post.liked || post.viewerReaction != nil,
            filled: post.liked || post.viewerReaction != nil,
            action: onLike
        )
        // Round 33: hearts burst out of the button when the post turns liked.
        .overlay(alignment: .leading) {
            if !reduceMotion {
                PostLikeBurst(trigger: likeBurst, tint: app.appearance.liveAccent)
                    .frame(width: 44, height: 44)
                    .padding(.leading, 4)
            }
        }
        .onChange(of: post.liked || post.viewerReaction != nil) { was, isOn in
            if isOn && !was { likeBurst += 1 }
        }
        .exclusiveReactionLongPress {
            HapticEngine.shared.play(.contextOpen)
            if let onReactLongPress {
                onReactLongPress()
            } else {
                showsReactionPicker = true
            }
        }
        .accessibilityIdentifier("home.action.like.\(post.id)")
        .accessibilityHint(app.actingActor.engagementPauseHint(.like)
                           ?? "Tap to like. Touch and hold for more reactions.")
        .accessibilityAction(named: Text("React")) {
            showsReactionPicker = true
            HapticEngine.shared.play(.contextOpen)
        }
    }

    private var likeSymbol: String {
        if let reaction = post.viewerReaction {
            return reaction.systemImage
        }
        return post.liked ? "heart.fill" : "heart"
    }

    private func actionButton(
        title: String,
        symbol: String,
        count: Int,
        active: Bool,
        filled: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 18, weight: .medium))
                    .symbolVariant(filled ? .fill : .none)
                    // Round 33: one bounce when it turns on.
                    .symbolEffect(.bounce, value: ModulaEffectGate.reduceMotion(reduceMotion) ? false : active)
                if count > 0 {
                    Text(Self.formatCount(count))
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .contentTransition(.numericText(value: Double(count)))
                        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: count)
                }
            }
            .foregroundStyle(active ? app.appearance.liveAccent : .secondary)
            .opacity(differentiateWithoutColor && active ? 1 : 1)
            .frame(minWidth: 44, minHeight: 44)
            .padding(.horizontal, 4)
            .contentShape(Rectangle())
            .overlay(alignment: .bottom) {
                if differentiateWithoutColor && active {
                    Capsule()
                        .fill(app.appearance.liveAccent)
                        .frame(width: 16, height: 2)
                        .offset(y: 4)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title)\(count > 0 ? ", \(count)" : "")\(active ? ", selected" : "")")
    }

    static func formatCount(_ value: Int) -> String { PostCountFormat.string(value) }
}

struct PostMetadata: View {
    let post: SocialPost

    var body: some View {
        HStack(spacing: 8) {
            if let feed = post.feed, !feed.isEmpty {
                Text(feed)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            Spacer(minLength: 0)
        }
        .accessibilityHidden(true)
    }
}

enum PostRendererRegistry {
    @MainActor
    @ViewBuilder
    static func content(
        for post: SocialPost,
        presentation: PostPresentation = .feed,
        videoCoordinator: FeedVideoCoordinator? = nil,
        onOpenPost: (() -> Void)? = nil,
        onOpenMedia: (@MainActor (SocialPostMedia) -> Void)?,
        onOpenModule: (@MainActor (SocialPostModule) -> Void)?
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let onOpenPost {
                // Not a Button, for the reason the card above already
                // records: inline links, Show more and now the spoiler
                // card's Reveal keep their own hit testing, which a
                // button inside a button does not reliably give them.
                PostBody(post: post)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onOpenPost)
                    .accessibilityElement(children: .contain)
                    .accessibilityAction(named: "Open Post", onOpenPost)
                    .accessibilityHint("Opens the full post")
            } else {
                PostBody(post: post, allowsCollapse: presentation != .detail)
            }
            PostCanonicalContent(
                source: post,
                presentation: presentation,
                videoCoordinator: videoCoordinator,
                onOpenAttachment: { attachment in
                    if let media = post.media.first(where: { $0.id == attachment.id }) { onOpenMedia?(media) }
                },
                onOpenModule: onOpenModule
            )
        }
    }
}

/// Heart that pops over media after a double-tap like. Reduce Motion (system or
/// Settings → Battery & Data → Extra motion reduction) swaps the pop for a fade.
struct DoubleTapHeartBurst: View {
    let trigger: Int
    /// When set, hearts appear at this point in the view (TikTok-style). Nil = centre.
    var point: CGPoint? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.modulaFramelessFeedPost) private var frameless
    @State private var hearts: [Heart] = []

    private struct Heart: Identifiable, Equatable {
        let id: Int
        let point: CGPoint?
        let rotation: Double
        var alive = true
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                ForEach(hearts) { heart in
                    let origin = heart.point ?? CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
                    ZStack {
                        if !calm {
                            ForEach(0..<8, id: \.self) { index in
                                Image(systemName: "heart.fill")
                                    .font(.system(size: 12 + CGFloat(index % 3) * 3, weight: .bold))
                                    .foregroundStyle(Color(red: 1, green: 0.27, blue: 0.4).opacity(0.85))
                                    .offset(particleOffset(index, seed: heart.id, alive: heart.alive))
                            }
                        }
                        Image(systemName: "heart.fill")
                            .font(.system(size: 88, weight: .bold))
                            // Pink, never white: on a bright picture the
                            // white heart read only by its shadow
                            // (2026-12-15 post video).
                            .foregroundStyle(Color(red: 1, green: 0.27, blue: 0.4))
                            .shadow(color: frameless ? .clear : .black.opacity(0.35), radius: 14, y: 4)
                            .rotationEffect(.degrees(heart.rotation))
                            .scaleEffect(heart.alive ? 1 : (calm ? 1 : 0.35))
                            .opacity(heart.alive ? 1 : 0)
                    }
                    .position(origin)
                    .animation(calm ? .easeOut(duration: 0.15) : .spring(response: 0.26, dampingFraction: 0.52), value: heart.alive)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: trigger) { _, value in
            guard value > 0 else { return }
            let rotation = Double.random(in: -28...28)
            let heart = Heart(id: value, point: point, rotation: rotation, alive: true)
            hearts.append(heart)
            // Cap stacked hearts so long tap-spam stays light.
            if hearts.count > 6 { hearts.removeFirst(hearts.count - 6) }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(calm ? 400 : 500))
                if let idx = hearts.firstIndex(where: { $0.id == heart.id }) {
                    withAnimation(calm ? nil : .easeOut(duration: 0.28)) { hearts[idx].alive = false }
                }
                try? await Task.sleep(for: .milliseconds(320))
                hearts.removeAll { $0.id == heart.id }
            }
        }
    }

    private var calm: Bool { reduceMotion || ModulaPreferences.extraMotionReduction }

    private func particleOffset(_ index: Int, seed: Int, alive: Bool) -> CGSize {
        let angle = Double(index) / 8 * .pi * 2 + Double(seed) * 0.3
        let radius = alive ? 56.0 + Double(index % 3) * 10 : 8
        return CGSize(width: cos(angle) * radius, height: sin(angle) * radius - (alive ? 12 : 0))
    }
}

extension ModulaPreferences.CaptionSize {
    var lineSpacing: CGFloat {
        switch self {
        case .compact: 2
        case .standard: 4
        case .comfortable: 7
        }
    }
}

/// Non-observed frame holder (written during scroll, read when a link is tapped).
final class ModulaFrameBox {
    var frame: CGRect = .zero
    /// Last touch-down point on the card (global), with its time. Written by the
    /// card's tap tracker, read when a link is tapped — the touch-down precedes
    /// the link's openURL action, so this is always the current tap.
    var tapPoint: CGPoint?
    var tapDate: Date?

    /// The tapped link's rect: a small card centred on the last tap, fresh only.
    /// VoiceOver activation and stale taps fall back to the post frame (nil here).
    func linkRect() -> CGRect? {
        guard let tapPoint, let tapDate, Date().timeIntervalSince(tapDate) < 1.5 else { return nil }
        return ModulaBrowserMorph.linkRect(around: tapPoint, in: frame)
    }
}

// MARK: - Shared feed post

/// The one post shell for every list outside Home (Discover, Search, shelves): the Home
/// immersive card wired to the canonical PostActionController, so reactions, repost,
/// bookmark, share, double-tap and the "…" menu behave exactly like Home.
/// The frameless row owns its hairline and its Pinned context line: hosts add
/// no Divider, no Pinned label and no scroll-reveal fade or scale around it.
struct SharedFeedPostCard: View {
    let post: SocialPost
    var videoCoordinator: FeedVideoCoordinator? = nil
    var identifierPrefix: String = "feed"

    @Environment(AppEnvironment.self) private var app

    var body: some View {
        let resolved = app.posts.post(id: post.id).map { app.posts.resolved($0) } ?? app.posts.resolved(post)
        PostCard(
            post: resolved,
            showsActionRail: ModulaPostMapper.map(resolved).isMediaFirst,
            // No account-id guess: the card resolves primary,
            // acting, owned and role-held authors from the lists.
            onOpenPost: { open(resolved, .root) },
            onOpenAuthor: {
                guard let author = resolved.author else { return }
                app.navigation.push(.profile(author.routeID, .overview))
                HapticEngine.shared.play(.navigation)
            },
            onLike: {
                if !resolved.liked { app.actingActor.celebrateEngagement(.like) }
                Task {
                    app.postActions.ingest(resolved)
                    await app.postActions.toggleLike(resolved)
                    app.home.syncVisibleEngagement()
                }
            },
            onComment: { open(resolved, .comments) },
            onRepost: {
                app.actingActor.celebrateEngagement(.repost)
                Task {
                    app.postActions.ingest(resolved)
                    await app.postActions.toggleRepost(resolved)
                    app.home.syncVisibleEngagement()
                }
            },
            onSave: { toggleSave(resolved) },
            onShare: {
                ModulaMascotEvent.post(.share)
                PostSharing.share(resolved, app: app)
            },
            onContextAction: { handle($0, post: resolved) },
            onOpenMedia: { _ in open(resolved, .root) },
            onOpenModule: { module in
                app.navigation.push(.productHub(.module(module.id, .overview)))
                HapticEngine.shared.play(.navigation)
            },
            videoCoordinator: videoCoordinator,
            style: .immersive
        )
        .modifier(PostSwipeActions(
            enabled: resolved.media.count <= 1,
            warpTreatment: PostSwipeWarpPolicy.treatment(for: resolved),
            saved: resolved.saved,
            accent: app.appearance.liveAccent,
            onSave: {
                toggleSave(resolved)
                app.navigation.flash(resolved.saved ? "Removed from Bookmarks" : "Saved to Bookmarks", symbol: resolved.saved ? "bookmark.slash" : "bookmark.fill")
            },
            onShare: { PostSharing.share(resolved, app: app) }
,
            onReact: {
                if !resolved.liked { app.actingActor.celebrateEngagement(.like) }
                Task {
                    app.postActions.ingest(resolved)
                    await app.postActions.toggleLike(resolved)
                    app.home.syncVisibleEngagement()
                }
            },
            onComment: { open(resolved, .comments) },
            onRepost: {
                app.actingActor.celebrateEngagement(.repost)
                Task {
                    app.postActions.ingest(resolved)
                    await app.postActions.toggleRepost(resolved)
                    app.home.syncVisibleEngagement()
                }
            },
            onCopyLink: { PostSharing.copyLink(resolved, app: app) }
        ))

        .accessibilityIdentifier("\(identifierPrefix).post.\(resolved.id)")
        .onAppear {
            CreatorImpressionTracker.shared.recordPost(
                resolved.id,
                isOwn: app.postOwnership(for: resolved).isOwn,
                app: app
            )
        }
    }

    private func open(_ post: SocialPost, _ section: PostSection) {
        app.postActions.ingest(post)
        app.navigation.push(.post(post.id, section))
        HapticEngine.shared.play(.navigation)
    }

    private func toggleSave(_ post: SocialPost) {
        if !post.saved { ModulaMascotEvent.post(.save) }
        Task {
            app.postActions.ingest(post)
            await app.postActions.toggleSave(post)
            app.home.syncVisibleEngagement()
        }
    }

    private func handle(_ action: ModulaContextAction, post: SocialPost) {
        switch action.id {
        case "save": toggleSave(post)
        case "save-collection":
            app.navigation.presented = .collectionPicker(postID: post.id)
            HapticEngine.shared.play(.contextOpen)
        case "copy-link":
            PostSharing.copyLink(post, app: app)
        case "share":
            app.navigation.presented = .universalShare(.post(
                id: post.id, authorName: post.author?.displayName, excerpt: post.text, hasMedia: !post.media.isEmpty
            ))
            Task { await app.postActions.recordShare(post) }
        case "hide", "not-interested":
            // Find 164A: in-memory only, nothing learns from it.
            app.postActions.hideLocally(post)
            app.home.syncVisibleEngagement()
            // Round 58: hiding was silent with no way back; now a toast with Undo.
            app.navigation.flash(PostFeedbackTruth.postHiddenForNow, symbol: "eye.slash", actionTitle: "Undo") {
                app.postActions.unhideLocally(post)
                app.home.syncVisibleEngagement()
            }
        case "mute-author":
            guard let author = post.author else { return }
            Task {
                if await app.profile.mute(profileID: author.id) {
                    app.postActions.hideLocally(post)
                    app.navigation.flash("Muted @\(author.handle)", symbol: "speaker.slash")
                }
            }
        case "report", "spam":
            // Sent here, against the post itself. This used to open
            // the post page for "report" -- whose handler dropped it
            // -- and drop "spam" outright.
            PostMenuExecutor.reportAction(action.id, post: post, ownership: app.postOwnership(for: post), app: app)
        case "block-author":
            // The block confirmation lives on the post page.
            open(post, .root)
        case "edit-post": app.navigation.push(.post(post.id, .edit))
        case "delete": Task { _ = await app.postActions.deletePost(post) }
        default: break
        }
    }
}


/// Speed: every feed card formatted two long date strings on each body pass (tooltip + VoiceOver
/// label). Dates repeat across re-renders, so the strings are cached (main actor, bounded).
@MainActor
enum ModulaPostDateText {
    private static var completeCache: [Date: String] = [:]
    private static var postedCache: [Date: String] = [:]

    static func complete(_ date: Date) -> String {
        if let hit = completeCache[date] { return hit }
        if completeCache.count > 800 { completeCache.removeAll(keepingCapacity: true) }
        let value = date.formatted(date: .complete, time: .shortened)
        completeCache[date] = value
        return value
    }

    static func posted(_ date: Date) -> String {
        if let hit = postedCache[date] { return hit }
        if postedCache.count > 800 { postedCache.removeAll(keepingCapacity: true) }
        let value = "Posted \(date.formatted(date: .long, time: .shortened))"
        postedCache[date] = value
        return value
    }
}

/// Find 445: the hidden runs of a post, in source order, from the one
/// parser that decides what is hidden -- never a second scan that could
/// disagree with the redaction above it. Empty when nothing is hidden,
/// so an ordinary post carries no card and no extra work beyond the
/// parser's own cheap marker check.
enum PostSpoilerSegments {
    static func segments(in text: String) -> [String] {
        ModulaMarkup.hiddenContentRanges(in: text).compactMap { range in
            Range(range, in: text).map { String(text[$0]) }
        }.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }
}
