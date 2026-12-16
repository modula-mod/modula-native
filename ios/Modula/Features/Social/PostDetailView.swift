import SwiftUI
import UIKit

// MARK: - Post screen layout policy

/// The one hierarchy a post gets when it is opened. This is deliberately
/// derived from the payload that is actually present, never from the
/// declared kind alone: a post labelled "video" with no video attachment
/// must not open as an empty player, and a poll or quote carried by a
/// photo post stays in that photo post's story sheet instead of replacing
/// the picture.
enum PostDetailVariant: Equatable, Sendable {
    case photo, gallery, video, article, poll, quote, audio, document, link, module, text

    var isMediaHero: Bool {
        self == .photo || self == .gallery || self == .video
    }

    /// Quiet section label for the variants whose content needs naming.
    /// Photos, plain writing and articles name themselves; a second
    /// "Article" or "Post" label above them would be chrome, not design.
    var eyebrow: (title: String, symbol: String)? {
        switch self {
        case .poll: ("Poll", "chart.bar.fill")
        case .quote: ("Quote", "quote.bubble.fill")
        case .audio: ("Audio", "waveform")
        case .document: ("File", "doc.fill")
        case .link: ("Link", "link")
        case .module: ("Module", "shippingbox.fill")
        case .photo, .gallery, .video, .article, .text: nil
        }
    }
}

struct PostDetailVisibilityLabel: Equatable, Sendable {
    let title: String
    let symbol: String
}

/// Pure post-screen decisions, pinned by tests without a device.
enum PostDetailLayoutPolicy {
    /// Hero kinds are the pages the media stage can really show;
    /// attachment kinds are everything the canonical renderer carries.
    static func variant(
        heroKinds: [AttachmentKind],
        attachmentKinds: [AttachmentKind],
        hasArticle: Bool,
        hasPoll: Bool,
        hasQuote: Bool,
        hasLink: Bool,
        hasModule: Bool
    ) -> PostDetailVariant {
        if heroKinds.count > 1 { return .gallery }
        if let hero = heroKinds.first {
            return hero == .video ? .video : .photo
        }
        if hasArticle { return .article }
        if attachmentKinds.first == .audio { return .audio }
        if let first = attachmentKinds.first, first == .pdf || first == .document || first == .unknown {
            return .document
        }
        if hasPoll { return .poll }
        if hasQuote { return .quote }
        if hasLink { return .link }
        if hasModule { return .module }
        return .text
    }

    // Opened media is sized by PostMediaAspectPolicy alone: exact
    // aspect for conventional media, whole tall/wide/unknown media,
    // side-by-side carousels. No detail clamp re-crops it here.

    /// The story sheet laps a still picture, never a player: a video's
    /// progress and controls live at its bottom edge, and an unavailable
    /// stage has nothing to lap. A wide landscape is already short, with
    /// the floating bar over its top, so the sheet starts under it
    /// instead of taking another 28 points of the picture.
    static func sheetOverlap(
        variant: PostDetailVariant,
        isMissingMedia: Bool,
        containsVideo: Bool = false,
        aspectRatio: CGFloat? = nil
    ) -> CGFloat {
        guard variant.isMediaHero, variant != .video, !containsVideo, !isMissingMedia else { return 0 }
        if let aspectRatio, aspectRatio >= 1.4 { return 0 }
        return 28
    }

    /// Full screen belongs to the page on show, not to the variant: a
    /// gallery page that is a ready video gets the same door a lone
    /// video does, and a video that is still processing or has nothing
    /// to play gets no door to an empty player.
    static func showsVideoExpand(current: ModulaAttachment?) -> Bool {
        guard let current else { return false }
        return current.kind == .video
            && current.resolvedRemoteState == .ready
            && !current.isMissingMedia
    }

    /// Page dots are real buttons, so they keep a real target: the full
    /// 44 points while eight of them fit, and 36 for the nine or ten a
    /// hero can hold, which is the widest that still fits a small phone.
    static func pageDotTargetWidth(count: Int) -> CGFloat {
        count <= 8 ? 44 : 36
    }

    /// Only an established audience is named. Unknown stays unknown,
    /// exactly as the sharing gate treats it.
    static func visibilityLabel(_ visibility: PostVisibility) -> PostDetailVisibilityLabel? {
        switch visibility {
        case .public: PostDetailVisibilityLabel(title: "Public", symbol: "globe")
        case .followers: PostDetailVisibilityLabel(title: "Followers", symbol: "person.2.fill")
        case .private: PostDetailVisibilityLabel(title: "Private", symbol: "lock.fill")
        case .unknown: nil
        }
    }

    /// Short writing is the picture on a text post, so it is set large;
    /// anything longer returns to reading size before it becomes a wall.
    static func usesDisplayText(characterCount: Int) -> Bool {
        characterCount > 0 && characterCount <= 180
    }

    /// The compact identity in the bar appears only once the post itself
    /// has left, so the author is never named twice on one screen.
    static func compactTitleVisible(headerMaxY: CGFloat, topClearance: CGFloat) -> Bool {
        topClearance > 0 && headerMaxY <= topClearance + 4
    }

    /// The context row under the identity exists only when it has
    /// something of its own to say. Visibility sits beside the time
    /// and the full date is one tap on the time itself, so an ordinary
    /// post reclaims the whole band the date row used to take
    /// (Andrei, 2026-12-15).
    static func showsContextRow(isEdited: Bool, location: String?) -> Bool {
        isEdited || location != nil
    }

    /// True while the floating bar is over the hero or the backing
    /// stretched above it, which is the only time it takes the dark
    /// scheme. Pulling down moves the hero's own top past the bar,
    /// but its black backing still covers the bar, so only the hero's
    /// bottom leaving ends this; the old top-edge check flipped the
    /// buttons light mid-pull.
    static func heroUnderChrome(frame: CGRect, topClearance: CGFloat) -> Bool {
        topClearance > 0 && frame.maxY > topClearance * 0.45
    }
}

/// One piece of an opened post, in the order the sheet renders it.
/// The sheet draws exactly these slots, so a piece that is in the plan
/// is on screen and a piece that is not is a test failure, not a
/// branch somebody forgot.
enum PostDetailContentSlot: Equatable, Sendable, Identifiable {
    case article
    case text
    /// Shown community note, poll and quote, as one `PostExtras`.
    case extras
    case translation
    case featuredAudio(ModulaAttachment)
    /// Every canonical block the hero did not claim, through the
    /// canonical renderer.
    case sheetBlocks
    case module(SocialPostModule)

    var id: String {
        switch self {
        case .article: "article"
        case .text: "text"
        case .extras: "extras"
        case .translation: "translation"
        case .featuredAudio(let attachment): "audio:\(attachment.id)"
        case .sheetBlocks: "blocks"
        case .module(let module): "module:\(module.id)"
        }
    }
}

/// What an opened post renders, decided once for every variant.
///
/// The first version of this screen decided content per variant, and
/// the variants quietly disagreed: a shown community note vanished
/// when a captioned photo had no poll or quote, an article dropped
/// the PDF it carried, a picture dropped its audio and files, and a
/// lone audio post lost its place and module (PR 758 review). So the
/// variant now only chooses the hierarchy. Completeness lives here:
///
/// - the hero claims its pages by attachment, once each, and every
///   canonical block it did not claim stays in the sheet, including
///   media past the hero's ten pages and media behind a file;
/// - `PostExtras` is one slot in every plan, and the text renders
///   without its own copy, so the note, poll and quote appear exactly
///   once whether or not there is writing;
/// - the module and the place have one owner each, stripped from the
///   canonical context so the renderer cannot chip them a second
///   time, and the audio title stays in the player that names it
///   instead of returning as a duplicate chip.
struct PostDetailContentPlan: Equatable, Sendable {
    let heroAttachmentIDs: [AttachmentID]
    let slots: [PostDetailContentSlot]
    /// The canonical post the sheet renderer draws: unclaimed blocks
    /// only, with the module, place and audio title removed above.
    let sheetPost: ModulaPost
    /// The place, for the context line's real search.
    let location: String?

    var sheetBlocks: [PostContentBlock] { sheetPost.content }

    static func resolve(
        post: ModulaPost,
        heroPages: [ModulaAttachment],
        variant: PostDetailVariant,
        hasArticle: Bool,
        hasText: Bool
    ) -> Self {
        let hero = variant.isMediaHero ? heroPages : []
        // Claim by occurrence, not by set membership: a payload that
        // somehow repeats an attachment id still renders the copy the
        // hero did not take.
        var unclaimed = Dictionary(grouping: hero, by: \.id).mapValues { $0.count }
        func claimHero(_ id: AttachmentID) -> Bool {
            guard let count = unclaimed[id], count > 0 else { return false }
            unclaimed[id] = count - 1
            return true
        }

        var blocks: [PostContentBlock] = []
        for block in post.content {
            switch block {
            case .image(let value):
                if !claimHero(value.attachment.id) { blocks.append(block) }
            case .video(let value):
                if !claimHero(value.attachment.id) { blocks.append(block) }
            case .imageGallery(let value):
                let remaining = value.attachments.filter { !claimHero($0.id) }
                // The canonical gallery shows ten, so a longer
                // remainder becomes galleries it can really draw
                // instead of one that silently stops at ten.
                var start = 0
                while start < remaining.count {
                    let chunk = Array(remaining[start..<min(start + 10, remaining.count)])
                    if chunk.count == 1 {
                        blocks.append(.image(.init(attachment: chunk[0])))
                    } else {
                        blocks.append(.imageGallery(.init(attachments: chunk)))
                    }
                    start += 10
                }
            case .pdf, .document, .audio, .link:
                blocks.append(block)
            }
        }

        // A lone ready audio attachment keeps the music player. One
        // that is still processing stays a canonical block, because
        // that renderer is the one that says so honestly.
        var featuredAudio: ModulaAttachment?
        if hero.isEmpty, variant != .article, post.content.count == 1,
           case .audio(let value)? = post.content.first,
           value.attachment.resolvedRemoteState == .ready {
            featuredAudio = value.attachment
            blocks = []
        }

        var sheetContext = post.context
        sheetContext.module = nil
        sheetContext.location = nil
        sheetContext.audioTitle = nil
        let sheetPost = ModulaPost(
            id: post.id,
            author: post.author,
            createdAt: post.createdAt,
            editedAt: post.editedAt,
            body: post.body,
            content: blocks,
            context: sheetContext,
            engagement: post.engagement)

        // An article post's writing is the article, as it always was;
        // a picture's caption is still its own text, with the article
        // card under it.
        let showsText = hasText && variant != .article
        var slots: [PostDetailContentSlot] = []
        if hasArticle, variant == .article { slots.append(.article) }
        if showsText { slots.append(.text) }
        slots.append(.extras)
        // Translation follows the writing the payload carries, not
        // the text slot: an article card owns the visible writing,
        // but the post text beside it (the fallback body of an
        // article with no article object, or a caption) is still
        // real, translatable writing, and main rendered the block
        // after the article card. Gating this on showsText left the
        // menu offering Translate with no view to appear (PR 758
        // re-review). An article published the normal way carries
        // no post text, so it gets no slot and no menu row. The
        // block itself renders nothing until translation is asked
        // for, so the article is never drawn twice.
        if hasText { slots.append(.translation) }
        if hasArticle, variant != .article { slots.append(.article) }
        if let featuredAudio { slots.append(.featuredAudio(featuredAudio)) }
        if !blocks.isEmpty || sheetContext.collection != nil || sheetContext.topic != nil {
            slots.append(.sheetBlocks)
        }
        if let module = post.context.module { slots.append(.module(module)) }

        return Self(
            heroAttachmentIDs: hero.map(\.id),
            slots: slots,
            sheetPost: sheetPost,
            location: post.context.location)
    }
}

struct PostDetailView: View {
    let postID: String
    var section: PostSection = .root

    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.shellChromeMetrics) private var shellChromeMetrics
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var post: SocialPost?
    @State private var loadError: String?
    @State private var isLoading = true
    @State private var focusComposerRequest = 0
    @State private var showsShareSheet = false
    @State private var attachmentViewerItem: ModulaAttachment?
    @State private var confirmDelete = false
    @State private var deleting = false
    @State private var deleteError: String?
    /// Bumped when a deletion fails, so the hold never stays committed
    /// over a post that is still there.
    @State private var deleteReset = 0
    /// Set when the deletion succeeded; the page leaves in the sheet's
    /// onDismiss, so dismiss() is never asked to do both jobs at once.
    @State private var deletedPost = false
    @State private var giftsLive = false
    @State private var showsGiftSheet = false
    @State private var editText = ""
    @State private var moreFrame: CGRect = .zero
    /// The post has scrolled away, so the bar carries the identity.
    @State private var compactTitleVisible = false
    /// The floating bar is over the media hero right now.
    @State private var heroUnderChrome = false

    /// Status bar / Dynamic Island plus the system bar the hero floats
    /// under. The same window measurement Profile's full-bleed cover
    /// uses, because this screen ignores the top safe area too.
    private var topClearance: CGFloat {
        ProfileFullBleedMetrics.windowSafeAreaTop + 52
    }

    /// The same resolved ownership as every card: a managed post
    /// opened from the feed keeps no stranger row and no gift row,
    /// and only the primary -- the one standing the edit route
    /// accepts -- reaches the editor.
    private var ownership: PostOwnership {
        post.map { app.postOwnership(for: $0) } ?? .other
    }

    var body: some View {
        Group {
            switch section {
            case .comments:
                commentsDestination
            case .reactions:
                // Bug fix: the summary was never passed, so the breakdown never showed.
                ReactionPeopleView(postID: postID, summary: app.postActions.cachedPost(id: postID)?.engagement.reactionSummary)
            case .quotes:
                PostQuotesView(postID: postID)
            case .edit:
                editDestination
            case .root:
                rootDestination
            }
        }
        .modulaCanvas()
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .task(id: postID) { await load() }
        .task(id: post?.author?.handle) { await loadGiftState() }
        .sheet(isPresented: $showsShareSheet) {
            Group {
                // Shared-sheet step 5.
                ModulaSheet(sizing: .content()) {
                    if let post {
                        PostShareSheet(post: post) {
                            showsShareSheet = false
                        }
                    }
                }
                }
            .modulaSheetStyle()
        }
        .fullScreenCover(item: $attachmentViewerItem) { item in
            AttachmentViewerRouter(attachment: item, imageGallery: postImageGallery, caption: post?.text.map(ModulaRichText.plainText), shareGate: .post(postID)) { attachmentViewerItem = nil }
        }
        .sheet(isPresented: $confirmDelete, onDismiss: {
            if deletedPost { dismiss() }
        }) {
            // Find 442: deleting your own post is irreversible and a
            // confirmation dialog's destructive row sits one stray tap
            // away, so this one confirmation earns a sustained hold —
            // with the control's equal non-hold button built in, Cancel
            // beside it, and no undo promised where none exists. The
            // context menu's own delete stage is untouched.
            Group {
                ModulaSheet(sizing: .content()) {
                    VStack(alignment: .leading, spacing: ModulaSpacing.md) {
                        Text("Delete this post?")
                            .font(.headline)
                        Text("This can’t be undone.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if let deleteError {
                            Text(deleteError)
                                .font(.footnote)
                                .foregroundStyle(.red)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("post.delete.error")
                        }
                        ModulaHoldToConfirm(
                            title: "Hold to delete",
                            confirmTitle: deleting ? "Deleting…" : "Delete Post",
                            isEnabled: !deleting,
                            resetToken: deleteReset
                        ) {
                            Task {
                                deleting = true
                                deleteError = nil
                                if let post, await app.postActions.deletePost(post) {
                                    deleting = false
                                    deletedPost = true
                                    confirmDelete = false
                                } else {
                                    deleting = false
                                    deleteError = app.postActions.lastError ?? "Could not delete post."
                                    deleteReset += 1
                                }
                            }
                        }
                        Button("Cancel") { confirmDelete = false }
                            .frame(maxWidth: .infinity, minHeight: ModulaLayout.minimumTouch)
                            .disabled(deleting)
                            .accessibilityIdentifier("post.delete.cancel")
                    }
                    .padding(ModulaLayout.contentInset)
                    .accessibilityIdentifier("post.delete.sheet")
                }
            }
            .modulaSheetStyle()
            // Cancel is disabled in flight; a swipe must not do what
            // the button cannot.
            .interactiveDismissDisabled(deleting)
        }
        .accessibilityIdentifier("native.post")
        .accessibilityValue(RouteSerializer.serialize(.post(postID, section)))
    }

    private var postImageGallery: [ModulaAttachment] {
        guard let post else { return [] }
        return post.media
            .map(ModulaPostMapper.attachment)
            .filter { $0.kind == .image || $0.kind == .video }
    }

    /// The opened post, not a feed card under a header slab. The system
    /// bar stays (its glass back button, the post menu and swipe-back are
    /// the system's own) with its material hidden, and the page ignores
    /// the top safe area so a picture really starts at the physical top
    /// edge and the controls float over it. Writing variants take the
    /// same clearance as padding instead, so nothing ever sits under the
    /// bar. The top scroll edge is hidden for the same reason Profile
    /// hides it: a soft blur band over the hero would be the old slab in
    /// a new coat.
    @ViewBuilder
    private var rootDestination: some View {
        Group {
                if isLoading && post == nil {
                    skeleton
                } else if let loadError, post == nil {
                    unavailable(loadError)
                } else if let base = post {
                    let resolved = app.posts.resolved(base)
                    PostCommentsView(
                        postID: postID,
                        header: AnyView(
                            VStack(alignment: .leading, spacing: 14) {
                                detailChrome(resolved)
                                    // The post itself, not the gift row
                                    // and assistant under it: the compact
                                    // identity arrives when the identity
                                    // in the sheet has really left. Bool
                                    // output only, never per scroll frame.
                                    .onGeometryChange(for: Bool.self) { [topClearance] proxy in
                                        PostDetailLayoutPolicy.compactTitleVisible(
                                            headerMaxY: proxy.frame(in: .global).maxY,
                                            topClearance: topClearance)
                                    } action: { compactTitleVisible = $0 }
                                engagementSummary(resolved)
                                giftRow(resolved)
                                InFeedAssistantSection(post: resolved)
                            }
                        ),
                        commentCount: resolved.replyCount,
                        postAuthorID: resolved.author?.id,
                        focusComposerRequest: focusComposerRequest
                    )
                }
        }
        // Skeleton → post crossfades instead of snapping.
        .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: post == nil)
        .ignoresSafeArea(.container, edges: .top)
        .modulaCustomScrollEdge(.top)
        .modulaImmersiveSystemNavigation()
        .navigationTitle(navigationTitle)
        .toolbar { rootToolbarContent }
        // Over the hero the bar is dark-scheme glass on the hero's own
        // top scrim, readable on a white picture and a black one; the
        // moment the hero leaves, the app's scheme is back.
        .toolbarColorScheme(heroUnderChrome ? .dark : nil, for: .navigationBar)
        .onChange(of: postID) { _, _ in
            compactTitleVisible = false
            heroUnderChrome = false
        }
    }

    private var commentsDestination: some View {
        PostCommentsView(postID: postID, isSheet: false)
            .modulaSoftScrollEdge()
            .navigationTitle("Comments")
            .toolbar { toolbarContent }
    }

    @ViewBuilder
    private var editDestination: some View {
        if app.postActions.capabilities.editOwnPost, let post, ownership.canEditOrDelete {
            PostEditView(post: post, text: $editText) {
                Task {
                    if let updated = await app.postActions.editPost(post, text: editText) {
                        self.post = updated
                        app.navigation.open(.post(postID, .root))
                    }
                }
            }
            .modulaSoftScrollEdge()
            .navigationTitle("Edit Post")
        } else {
            ContentUnavailableView(
                "Editing unavailable",
                systemImage: "pencil.slash",
                description: Text("Post editing is not enabled for this account yet.")
            )
            .modulaSoftScrollEdge()
            .navigationTitle("Edit Post")
        }
    }

    private var navigationTitle: String {
        if let name = post?.author?.displayName {
            return "\(name) · Post"
        }
        return "Post"
    }

    /// The shared post shell in its detail presentation: the same
    /// reaction picker, media pipeline, double-tap, long-press menu and
    /// sharing gate as the feed, laid out as a screen instead of a card.
    /// Comments live inline below, so a comment intent focuses the
    /// inline composer.
    private func detailChrome(_ post: SocialPost) -> some View {
        ImmersivePostCard(
            post: post,
            ownership: ownership,
            onOpenPost: {},
            onOpenAuthor: { openAuthor(post) },
            onLike: {
                if !post.liked { app.actingActor.celebrateEngagement(.like) }
                Task { await app.postActions.toggleLike(post); app.home.syncVisibleEngagement() }
            },
            onComment: { focusComposer() },
            onRepost: {
                app.actingActor.celebrateEngagement(.repost)
                Task { await app.postActions.toggleRepost(post); app.home.syncVisibleEngagement() }
            },
            onSave: {
                if !post.saved { ModulaMascotEvent.post(.save) }
                Task { await app.postActions.toggleSave(post); app.home.syncVisibleEngagement() }
            },
            onShare: {
                ModulaMascotEvent.post(.share)
                if PostSharing.method(copyAsLink: false) == .modulaSheet {
                    showsShareSheet = true
                } else {
                    PostSharing.send(post, app: app)
                }
            },
            onContextAction: { handleContext($0, post: post) },
            onOpenMedia: { attachmentViewerItem = ModulaPostMapper.attachment($0) },
            onOpenModule: { module in
                app.navigation.push(.productHub(.module(module.id, .overview)))
                HapticEngine.shared.play(.navigation)
            },
            showsCommentAffordances: false,
            style: .detail,
            detailTopClearance: topClearance,
            onDetailHeroUnderChrome: { heroUnderChrome = $0 }
        )
        // Flush, full-width: bleed past the conversation's content inset
        // and its 16 pt top padding, so the hero meets the physical top
        // edge and the story sheet meets both side edges. The sheet puts
        // the inset back for everything a person reads.
        .padding(.horizontal, -ModulaLayout.contentInset)
        .padding(.top, -16)
    }

    private func focusComposer() {
        HapticEngine.shared.play(.selection)
        focusComposerRequest += 1
    }

    /// Quotes are the one real destination the action dock does not
    /// already carry: the dock's reaction summary opens the breakdown
    /// (the server returns counts by type, `reactionsSummary`), and no
    /// likes or shares people list exists (`likesList` / `sharesList`
    /// are false), so a second "See reactions" line under the dock was
    /// the same door drawn twice. Find 210a: the quote count is the
    /// stored counter; the list itself may honestly show fewer (quotes
    /// this viewer cannot read) and says so there.
    @ViewBuilder
    private func engagementSummary(_ post: SocialPost) -> some View {
        if post.quoteCount > 0 {
            Button {
                app.navigation.open(.post(postID, .quotes))
                HapticEngine.shared.play(.navigation)
            } label: {
                HStack(spacing: ModulaSpacing.xs) {
                    Image(systemName: "quote.bubble").font(.caption.weight(.bold))
                    Text(PostQuotesLogic.countLabel(post.quoteCount))
                    Image(systemName: "chevron.right").font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                }
                .font(.footnote.weight(.semibold))
                .padding(.horizontal, 14)
                .frame(minHeight: 44)
                .contentShape(Capsule())
                .modulaGlass(in: Capsule(), interactive: true)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("post.quotes.count")
            .accessibilityHint("Opens the posts that quoted this one")
        }
    }

    private func unavailable(_ message: String) -> some View {
        ContentUnavailableView {
            Label("This post isn't available.", systemImage: "eye.slash")
        } description: {
            Text(message)
        } actions: {
            Button("Retry") { Task { await load() } }
        }
        .padding(.top, topClearance)
        .accessibilityIdentifier("post.unavailable")
    }

    /// The variant is not known yet, so the skeleton promises only what
    /// every post has: an identity, writing and the action dock. It
    /// never guesses a picture that may not exist.
    private var skeleton: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.md) {
            HStack(spacing: 12) {
                Circle().fill(Color.primary.opacity(0.08)).frame(width: 46, height: 46)
                VStack(alignment: .leading, spacing: 7) {
                    Capsule().fill(Color.primary.opacity(0.08)).frame(width: 132, height: 13)
                    Capsule().fill(Color.primary.opacity(0.06)).frame(width: 92, height: 10)
                }
            }
            VStack(alignment: .leading, spacing: 9) {
                Capsule().fill(Color.primary.opacity(0.07)).frame(maxWidth: .infinity).frame(height: 14)
                Capsule().fill(Color.primary.opacity(0.06)).frame(maxWidth: .infinity).frame(height: 14)
                Capsule().fill(Color.primary.opacity(0.05)).frame(width: 180, height: 14)
            }
            Capsule().fill(Color.primary.opacity(0.05)).frame(maxWidth: .infinity).frame(height: 56)
            HStack(spacing: 10) {
                Capsule().fill(Color.primary.opacity(0.06)).frame(width: 96, height: 12)
                Spacer()
                Capsule().fill(Color.primary.opacity(0.05)).frame(width: 64, height: 12)
            }
            Spacer(minLength: 0)
        }
        .redacted(reason: .placeholder)
        .padding(.horizontal, ModulaLayout.contentInset)
        .padding(.top, topClearance + ModulaSpacing.md)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .accessibilityIdentifier("post.skeleton")
        .accessibilityLabel("Loading post")
    }

    @ToolbarContentBuilder
    private var rootToolbarContent: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            if compactTitleVisible, let post, let author = post.author {
                Button {
                    openAuthor(post)
                } label: {
                    HStack(spacing: 7) {
                        ModulaAvatar(initials: author.initials, url: author.avatarURL, size: 26, name: author.displayName)
                        Text(author.displayName)
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                    }
                    .padding(.leading, 5)
                    .padding(.trailing, 12)
                    .frame(minHeight: 38)
                    .contentShape(Capsule())
                    .modulaGlass(in: Capsule(), interactive: true)
                }
                .buttonStyle(.plain)
                .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 6)))
                .accessibilityLabel("\(author.displayName), post")
                .accessibilityHint("Opens this identity")
                .accessibilityIdentifier("post.detail.compactIdentity")
            } else {
                // No title over the post itself: the identity is in the
                // story sheet, and a centred name would be the old slab
                // reduced to a label. The navigation title still exists
                // for the back-button menu and VoiceOver.
                Color.clear.frame(width: 1, height: 1).accessibilityHidden(true)
            }
        }
        toolbarContent
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            if let post {
                PostMenuButton(makeRequest: { menuRequest(for: post, anchor: $0) }) {
                    Image(systemName: "ellipsis")
                        .font(.body.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { moreFrame = $0 }
                .accessibilityIdentifier("post.detail.more")
            }
        }
    }

    private func menuRequest(for post: SocialPost, anchor: CGRect) -> PostMenuRequest {
        PostMenuRequest(
            post: post,
            ownership: ownership,
            anchor: anchor == .zero ? moreFrame : anchor,
            hooks: PostMenuHooks(
                onSave: { Task { await app.postActions.toggleSave(post) } },
                onShare: {
                    if PostSharing.method() == .modulaSheet {
                        showsShareSheet = true
                    } else {
                        PostSharing.share(post, app: app)
                    }
                },
                onContextAction: { action in handleContext(action, post: post) }
            )
        )
    }

    private func load() async {
        isLoading = true
        loadError = nil
        do {
            let loaded = try await app.postActions.loadPost(id: postID)
            post = loaded
            editText = loaded.text ?? ""
            isLoading = false
            // P15: the shown note arrives via the display endpoint, not the post
            // payload — fetch it without blocking the post itself.
            Task {
                if await app.postActions.refreshCommunityNote(loaded) != nil {
                    post = app.postActions.cachedPost(id: postID) ?? loaded
                }
            }
        } catch let api as APIError {
            if api == .invalidResponse || api.code == nil {
                loadError = "This post isn't available."
            } else {
                loadError = api.userFacingMessage
            }
            isLoading = false
        } catch {
            loadError = "This post isn't available."
            isLoading = false
        }
    }

    /// Send-a-gift row for other people's posts. Shown only when the
    /// status says payments can actually be accepted (monetisation on,
    /// provider configured, publishable key sent — audit 17; a loaded
    /// catalogue alone used to reveal it while paid features were off)
    /// and the catalogue is non-empty. Gifts go to the post's author;
    /// whether that author has monetisation enabled is enforced by the
    /// server when the gift is sent.
    @ViewBuilder
    private func giftRow(_ post: SocialPost) -> some View {
        if ownership == .other, app.auth.isSignedIn, giftsLive, let author = post.author {
            Button {
                showsGiftSheet = true
                HapticEngine.shared.play(.selection)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "gift")
                    Text("Send \(author.displayName) a gift")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 16)
                .frame(minHeight: 52)
                .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .modulaGlass(in: RoundedRectangle(cornerRadius: 18, style: .continuous), interactive: true)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("post.gift")
            .sheet(isPresented: $showsGiftSheet) {
                ModulaSheet(sizing: .form) {
                    GiftPickerSheet(target: .post(postId: post.id, authorHandle: author.handle, authorDisplayName: author.displayName))
                }
                .modulaSheetStyle()
            }
        }
    }

    private func loadGiftState() async {
        guard app.auth.isSignedIn, let handle = post?.author?.handle, !handle.isEmpty else {
            giftsLive = false
            return
        }
        do {
            let service = MonetisationService(client: app.client)
            guard try await service.status().canAcceptPayments else {
                giftsLive = false
                return
            }
            let catalogue = try await service.giftCatalogue()
            guard post?.author?.handle == handle else { return }
            giftsLive = !catalogue.isEmpty
        } catch {
            giftsLive = false
        }
    }

    private func openAuthor(_ post: SocialPost) {
        if let author = post.author {
            app.navigation.push(.profile(author.routeID, .overview))
            HapticEngine.shared.play(.navigation)
        }
    }

    private func handleContext(_ action: ModulaContextAction, post: SocialPost) {
        switch action.id {
        case "save":
            Task { await app.postActions.toggleSave(post) }
        case "save-collection":
            app.navigation.presented = .collectionPicker(postID: post.id)
            HapticEngine.shared.play(.contextOpen)
        case "copy-link":
            // Server copy first; a cached public visibility is not proof.
            PostSharing.copyLink(post, app: app)
        case "share":
            app.navigation.presented = .universalShare(.post(
                id: post.id,
                authorName: post.author?.displayName,
                excerpt: post.text,
                hasMedia: !post.media.isEmpty
            ))
        case "edit-post":
            app.navigation.open(.post(postID, .edit))
        case "delete":
            // A failure belongs to the attempt that made it, never to
            // the next opening.
            deleteError = nil
            confirmDelete = true
            HapticEngine.shared.play(.warning)
        case "hide", "not-interested":
            // Find 164A: in-memory only, nothing learns from it.
            app.postActions.hideLocally(post)
            app.navigation.flash(PostFeedbackTruth.postHiddenForNow, symbol: "eye.slash")
            dismiss()
        case "mute-author":
            // Actually mute (was: opened the author's profile).
            if let author = post.author {
                Task {
                    if await app.profile.mute(profileID: author.id) {
                        app.navigation.flash("Muted \(author.displayName)", symbol: "speaker.slash")
                    }
                }
            }
        case "report", "spam":
            // Against the post itself; the screen leaves only once
            // the server has the report, never on the tap.
            PostMenuExecutor.reportAction(action.id, post: post, ownership: ownership, app: app) {
                dismiss()
            }
        default:
            break
        }
    }
}

/// Post detail shares through the one sharing sheet, like everywhere
/// else. The bespoke copy/system list that lived here is gone.
struct PostShareSheet: View {
    let post: SocialPost
    var onDismiss: () -> Void

    var body: some View {
        ModulaShareSheet(payload: .post(
            id: post.id, authorName: post.author?.displayName,
            excerpt: post.text, hasMedia: !post.media.isEmpty))
            .accessibilityIdentifier("post.share.sheet")
    }
}

struct PostEditView: View {
    let post: SocialPost
    @Binding var text: String
    var onSave: () -> Void

    /// P13: the 1-hour / 5-edit policy, evaluated live so the screen never offers
    /// a save the server would reject.
    private var availability: PostEditPolicy.Availability {
        PostEditPolicy.availability(createdAt: post.createdAt, editCount: post.editCount)
    }

    private var canSave: Bool {
        if case .available = availability {
            return !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return false
    }

    var body: some View {
        Form {
            Section("Body") {
                TextField("What's happening?", text: $text, axis: .vertical)
                    .lineLimit(4...12)
                    .accessibilityIdentifier("post.edit.body")
            }
            // P13: the edit rules, in plain words, with what is left. Edited posts
            // carry an "Edited" label in the feed (see PostComponents).
            Section {
                Text("You can edit this post for 1 hour, up to 5 times.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                switch availability {
                case .available(let remaining):
                    Text("Edits left: \(remaining) · Editing closes \(post.editWindowEndsAt.formatted(date: .abbreviated, time: .shortened)).")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                case .windowClosed:
                    Text("The 1-hour editing window has closed.")
                        .font(.footnote)
                        .foregroundStyle(.red)
                case .limitReached:
                    Text("This post has already been edited 5 times.")
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
            }
            if post.hasMedia {
                Section {
                    Text("Media can't be edited here yet.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .modulaSoftScrollEdge()
        .safeAreaInset(edge: .bottom) {
            Button("Save", action: onSave)
                .buttonStyle(.modulaPrimary)
                .frame(maxWidth: .infinity)
                .padding()
                .disabled(!canSave)
                .accessibilityIdentifier("post.edit.save")
        }
    }
}
