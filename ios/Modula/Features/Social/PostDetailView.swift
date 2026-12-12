import SwiftUI
import UIKit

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
    @State private var giftsLive = false
    @State private var showsGiftSheet = false
    @State private var editText = ""
    @State private var moreFrame: CGRect = .zero

    private var isOwn: Bool {
        guard let handle = post?.author?.handle, let own = app.auth.account?.primaryHandle else { return false }
        return handle.caseInsensitiveCompare(own) == .orderedSame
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
                ModulaSheet(sizing: .form) {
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
            AttachmentViewerRouter(attachment: item, imageGallery: postImageGallery, caption: post?.text.map(ModulaRichText.plainText)) { attachmentViewerItem = nil }
        }
        .confirmationDialog("Delete this post?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete Post", role: .destructive) {
                Task {
                    if let post, await app.postActions.deletePost(post) {
                        dismiss()
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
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
                                    .modulaAppear()
                                engagementSummary(resolved)
                                    .modulaAppear(delay: 0.08)
                                giftRow(resolved)
                                    .modulaAppear(delay: 0.12)
                                InFeedAssistantSection(post: resolved)
                                    .modulaAppear(delay: 0.16)
                                Divider().opacity(0.45)
                            }
                        ),
                        focusComposerRequest: focusComposerRequest
                    )
                }
        }
        // Skeleton → post crossfades instead of snapping.
        .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: post == nil)
        .modulaSoftScrollEdge()
        .navigationTitle(navigationTitle)
        .toolbar { toolbarContent }
    }

    private var commentsDestination: some View {
        PostCommentsView(postID: postID, isSheet: false)
            .modulaSoftScrollEdge()
            .navigationTitle("Comments")
            .toolbar { toolbarContent }
    }

    @ViewBuilder
    private var editDestination: some View {
        if app.postActions.capabilities.editOwnPost, let post, isOwn {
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

    /// Same shell as the Home feed (ImmersivePostCard): reaction dock + emoji/colours, repost,
    /// bookmark, share, double-tap to like and the "…" menu. Comments live inline below, so the
    /// comment button is dropped and any comment intent focuses the inline composer.
    private func detailChrome(_ post: SocialPost) -> some View {
        ImmersivePostCard(
            post: post,
            isOwnPost: isOwn,
            onOpenPost: {},
            onOpenAuthor: { openAuthor(post) },
            onLike: {
                if !post.liked { ModulaMascotEvent.post(.like) }
                Task { await app.postActions.toggleLike(post); app.home.syncVisibleEngagement() }
            },
            onComment: { focusComposer() },
            onRepost: {
                ModulaMascotEvent.post(.repost)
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
            style: .detail
        )
        // Flush, full-width: bleed past the list's content inset with no gutter.
        .padding(.horizontal, -ModulaLayout.contentInset)
    }

    private func focusComposer() {
        HapticEngine.shared.play(.selection)
        focusComposerRequest += 1
    }

    /// The action bar already shows like/repost counts, so this is one quiet link to the
    /// lists instead of a second row of the same numbers.
    @ViewBuilder
    private func engagementSummary(_ post: SocialPost) -> some View {
        let reactions = max(post.reactionCount, post.likeCount)
        // Reactions and (find 210a) Quotes are the real destinations: the server returns
        // reaction counts by type (`reactionsSummary`), but no likes or shares
        // people list (`likesList` / `sharesList` are false), so a "See who liked
        // this" / "See who reposted this" link has no destination at all
        // (F-D3: the placeholder people-list screen was removed, along with
        // the .likes / .shares sections). Mirrors the gating in PostMenuExecutor /
        // ImmersivePostCard.openReactors.
        if reactions > 0 || post.quoteCount > 0 {
        HStack(spacing: ModulaSpacing.md) {
        if reactions > 0 {
            Button {
                app.navigation.open(.post(postID, .reactions))
                HapticEngine.shared.play(.navigation)
            } label: {
                HStack(spacing: ModulaSpacing.xxs) {
                    Text("See reactions")
                    Image(systemName: "chevron.right").font(.caption2.weight(.bold))
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(minHeight: 32)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(post.voiceOverSummary)
        }
        // Find 210a: the quote count is a real destination now. The count is
        // the stored counter; the list itself may honestly show fewer
        // (quotes this viewer cannot read) and says so there.
        if post.quoteCount > 0 {
            Button {
                app.navigation.open(.post(postID, .quotes))
                HapticEngine.shared.play(.navigation)
            } label: {
                HStack(spacing: ModulaSpacing.xxs) {
                    Image(systemName: "quote.bubble").font(.caption2.weight(.bold))
                    Text(PostQuotesLogic.countLabel(post.quoteCount))
                    Image(systemName: "chevron.right").font(.caption2.weight(.bold))
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(minHeight: 32)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("post.quotes.count")
            .accessibilityHint("Opens the posts that quoted this one")
        }
        }
        .padding(.top, ModulaSpacing.hairline)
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
        .padding(.top, 40)
        .accessibilityIdentifier("post.unavailable")
    }

    private var skeleton: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            HStack(spacing: 10) {
                Circle().fill(Color.primary.opacity(0.08)).frame(width: 36, height: 36)
                VStack(alignment: .leading, spacing: 6) {
                    Capsule().fill(Color.primary.opacity(0.08)).frame(width: 120, height: 12)
                    Capsule().fill(Color.primary.opacity(0.06)).frame(width: 80, height: 10)
                }
            }
            RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.06)).frame(height: 72)
            RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.05)).frame(height: 200)
            HStack {
                Capsule().fill(Color.primary.opacity(0.06)).frame(width: 44, height: 14)
                Capsule().fill(Color.primary.opacity(0.06)).frame(width: 44, height: 14)
                Capsule().fill(Color.primary.opacity(0.06)).frame(width: 44, height: 14)
            }
        }
        .redacted(reason: .placeholder)
        .padding(.top, ModulaSpacing.sm)
        .accessibilityIdentifier("post.skeleton")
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
            isOwn: isOwn,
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
        if !isOwn, app.auth.isSignedIn, giftsLive, let author = post.author {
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
                .padding(.vertical, 6)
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
            UIPasteboard.general.string = post.shareURL.absoluteString
            HapticEngine.shared.play(.lightImpact)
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
        default:
            break
        }
    }
}

struct PostShareSheet: View {
    let post: SocialPost
    var onDismiss: () -> Void
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                    if let author = post.author {
                        Text(author.displayName)
                            .font(.headline.weight(.semibold))
                    }
                    if let text = post.text, !text.isEmpty {
                        Text(ModulaRichText.attributed(text, revealSpoilers: false))
                            .font(.body)
                            .lineLimit(4)
                    }
                    Text(post.shareURL.absoluteString)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous))

                Button {
                    UIPasteboard.general.string = post.shareURL.absoluteString
                    HapticEngine.shared.play(.lightImpact)
                } label: {
                    Label("Copy Link", systemImage: "doc.on.doc")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .frame(minHeight: 48)
                        .padding(.horizontal, 14)
                        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: ModulaRadius.tile, style: .continuous))
                }
                .buttonStyle(.plain)

                ShareLink(item: PostSharing.shareText(for: post)) {
                    Label("Share", systemImage: "square.and.arrow.up")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .frame(minHeight: 48)
                        .padding(.horizontal, 14)
                        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: ModulaRadius.tile, style: .continuous))
                }
                .simultaneousGesture(TapGesture().onEnded {
                    Task { await app.postActions.recordShare(post) }
                    HapticEngine.shared.play(.lightImpact)
                })

                Spacer()
            }
            .padding(20)
            .modulaSoftScrollEdge()
            .navigationTitle("Share Post")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done", action: onDismiss)
                }
            }
        }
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
