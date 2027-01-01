import SwiftUI
import UIKit

/// Who the signed-in person is to a post's author, resolved from the
/// same facts as the identity screen (`ProfileViewerRelationship`):
/// the primary handle/account, the acting context, the owned
/// identities and the pages held by role. Ownership is deliberately
/// NOT a Bool, because the two questions a menu asks have different
/// answers (independent review of #762, 2026-12-14):
///
/// - Stranger actions (Report, Mark as spam, Block, Mute, Follow)
///   belong to `.other` alone. A managed company or page post is
///   never a stranger's, in the feed, in shared lists, in Reels or
///   on the identity itself.
/// - Edit and Delete belong to `.primary` alone, because that is
///   the only edit path that exists: the editor is the primary's,
///   and PATCH /v1/posts/:id sends no
///   `X-Acting-Actor` header (the acting write routes are post
///   create and comment create/reply only). Offering Edit to an
///   acting, owned-but-not-acting or page-Editor post led straight
///   to "Editing unavailable". When the server resolves acting on
///   the edit route and the client sends the header, `.acting` can
///   join `canEditOrDelete` -- not before.
enum PostOwnership: Equatable, Sendable {
    case primary, acting, owned, pageRole, other

    /// Not a stranger's post, in any standing.
    var isOwn: Bool { self != .other }
    /// The only standing the real edit/delete path accepts today.
    var canEditOrDelete: Bool { self == .primary }

    init(_ relationship: ProfileViewerRelationship) {
        switch relationship {
        case .primary: self = .primary
        case .acting: self = .acting
        case .owned: self = .owned
        case .pageRole: self = .pageRole
        case .other: self = .other
        }
    }

    /// Actor ids first, handles where a DTO carried no actor id --
    /// the identity screen's own resolution, never a second guess.
    /// An authorless post is a stranger's: nothing proves otherwise.
    static func resolve(
        author: SocialAuthor?,
        accountID: String?,
        primaryHandle: String?,
        actingActorID: String?,
        actingHandle: String?,
        owned: [(actorID: String, handle: String)],
        pages: [(actorID: String, handle: String)]
    ) -> PostOwnership {
        guard let author else { return .other }
        let isPrimary = (accountID.map { !$0.isEmpty && author.id == $0 } ?? false)
            || (primaryHandle.map {
                !$0.isEmpty && !author.handle.isEmpty
                    && author.handle.caseInsensitiveCompare($0) == .orderedSame
            } ?? false)
        return PostOwnership(ProfileViewerRelationship.resolve(
            isPrimary: isPrimary,
            actorID: author.actorID,
            handle: author.handle,
            actingActorID: actingActorID,
            actingHandle: actingHandle,
            owned: owned,
            pages: pages))
    }

    /// The ownership-dependent rows of the LIVE post menu
    /// (`PostOptionsMenuContent`, reached through `PostMenuRequest`)
    /// and of the data menu beside it, from one place so the two can
    /// never disagree and the live rows are testable without a view.
    func menuRows(capabilities: PostBackendCapabilities) -> PostMenuRows {
        PostMenuRows(
            interactions: isOwn && (capabilities.likesList || capabilities.reactionsList || capabilities.reactionsSummary),
            edit: canEditOrDelete && capabilities.editOwnPost,
            delete: canEditOrDelete && capabilities.deleteOwnPost,
            authorActions: self == .other,
            feedback: self == .other && !PostFeedbackTruth.actionIDs(isOwn: false, capabilities: capabilities).isEmpty,
            report: self == .other && capabilities.reportPost)
    }
}

struct PostMenuRows: Equatable, Sendable {
    var interactions: Bool
    var edit: Bool
    var delete: Bool
    var authorActions: Bool
    var feedback: Bool
    var report: Bool
}

extension AppEnvironment {
    /// The one ownership source every post host reads: the account,
    /// the acting context, `GET /v1/me/identities` and
    /// `GET /v1/me/pages` (both lists are loaded by the shell for
    /// the signed-in account, and again by the identity screen).
    /// A card that was handed no ownership resolves it here instead
    /// of defaulting to a stranger. Honest limit: until those lists
    /// land, or if their load failed, a managed author can still
    /// read as `.other` -- the acting context and the primary are
    /// known without them, an owned or role-held page is not.
    func postOwnership(for post: SocialPost) -> PostOwnership {
        PostOwnership.resolve(
            author: post.author,
            accountID: auth.account?.accountId,
            primaryHandle: auth.account?.primaryHandle,
            actingActorID: actingActor.actingActorId,
            actingHandle: actingActor.actingHandle ?? actingActor.actingProfile?.handle,
            owned: identities.secondaryIdentities.map { (actorID: $0.actorId, handle: $0.handle) },
            pages: actingActor.pages.map { (actorID: $0.actorId, handle: $0.handle) })
    }
}

/// Ownership-aware post context actions built on ModulaContextAction primitives.
enum PostContextActions {
    static func menu(
        isOwn: Bool,
        saved: Bool,
        capabilities: PostBackendCapabilities = .production
    ) -> [ModulaContextAction] {
        menu(ownership: isOwn ? .primary : .other, saved: saved, capabilities: capabilities)
    }

    static func menu(
        ownership: PostOwnership,
        saved: Bool,
        capabilities: PostBackendCapabilities = .production
    ) -> [ModulaContextAction] {
        // Same action set as the live options menu (accessibility / VoiceOver),
        // reading the same ownership rows: a managed post keeps no stranger
        // row and gains no edit row the editor would refuse.
        let rows = ownership.menuRows(capabilities: capabilities)
        if ownership.isOwn {
            var items: [ModulaContextAction] = [
                .init(id: "share", title: "Share", systemImage: "square.and.arrow.up"),
                .init(id: "copy-link", title: "Copy link", systemImage: "link"),
            ]
            if capabilities.save {
                items.append(.init(id: "save", title: saved ? "Saved" : "Save", systemImage: saved ? "bookmark.fill" : "bookmark"))
                items.append(.init(id: "save-collection", title: "Collection", systemImage: "rectangle.stack.badge.plus"))
            }
            if rows.interactions {
                items.append(.init(id: "interactions", title: "View Post Interactions", systemImage: "chart.bar"))
            }
            if rows.edit { items.append(.init(id: "edit-post", title: "Edit post", systemImage: "pencil")) }
            if rows.delete {
                items.append(.init(id: "delete", title: "Delete post", systemImage: "trash", role: .destructive))
            }
            return items
        }
        var items: [ModulaContextAction] = [
            .init(id: "share", title: "Share", systemImage: "square.and.arrow.up"),
            .init(id: "copy-link", title: "Copy link", systemImage: "link"),
            .init(id: "send-message", title: "Send in message", systemImage: "paperplane"),
        ]
        if capabilities.save {
            items.insert(.init(id: "save", title: saved ? "Remove from Saved" : "Save", systemImage: saved ? "bookmark.fill" : "bookmark"), at: 3)
            items.insert(.init(id: "save-collection", title: "Add to collection", systemImage: "rectangle.stack.badge.plus"), at: 4)
        }
        for id in PostFeedbackTruth.actionIDs(isOwn: false, capabilities: capabilities) {
            items.append(id == "not-interested"
                ? .init(id: id, title: "Not interested in this post", systemImage: "eye.slash")
                : .init(id: id, title: "Hide post", systemImage: "rectangle.slash"))
        }
        if capabilities.muteAuthor {
            items.append(.init(id: "mute-author", title: "Mute author", systemImage: "speaker.slash"))
        }
        if capabilities.communityNotesCreate {
            items.append(.init(id: "community-note", title: "Add a Community Note", systemImage: "megaphone"))
        }
        if rows.report {
            items.append(.init(id: "report", title: "Report post", systemImage: "flag", role: .destructive))
            items.append(.init(id: "spam", title: "Mark as spam", systemImage: "exclamationmark.octagon", role: .destructive))
        }
        return items
    }

    /// Legacy helper kept for ImmersivePostContextPanel stubs; routes to the shared X set.
    static func immersivePanel(
        isOwn: Bool,
        saved: Bool,
        capabilities: PostBackendCapabilities = .production
    ) -> [ModulaContextAction] {
        menu(isOwn: isOwn, saved: saved, capabilities: capabilities)
    }

    static func immersivePanel(
        ownership: PostOwnership,
        saved: Bool,
        capabilities: PostBackendCapabilities = .production
    ) -> [ModulaContextAction] {
        menu(ownership: ownership, saved: saved, capabilities: capabilities)
    }

    /// X-style author section (@handle: Follow, Mute, Block).
    static func authorActions(capabilities: PostBackendCapabilities = .production) -> [ModulaContextAction] {
        var items: [ModulaContextAction] = [
            .init(id: "follow-author", title: "Follow", systemImage: "person.badge.plus")
        ]
        if capabilities.muteAuthor {
            items.append(.init(id: "mute-author", title: "Mute", systemImage: "speaker.slash"))
        }
        items.append(.init(id: "block-author", title: "Block", systemImage: "hand.raised", role: .destructive, accessibilityLabel: "Block author"))
        return items
    }

    static func railContextActions(
        isOwn: Bool = false,
        saved: Bool,
        capabilities: PostBackendCapabilities = .production
    ) -> [ModulaContextAction] {
        // Same set as PostMenuOverlay — never the old light system-menu
        // items, and never a stranger's set for your own post: this
        // hard-coded isOwn false, so the rail offered Report post and
        // Mark as spam on the author's own post (2026-12-14 video).
        // The live rail opens `PostMenuRequest`; this data spelling
        // stays for the menu-truth tests that pin every builder.
        menu(isOwn: isOwn, saved: saved, capabilities: capabilities)
    }

    static func commentMenu(
        isOwn: Bool,
        capabilities: PostBackendCapabilities = .production
    ) -> [ModulaContextAction] {
        if isOwn {
            var items: [ModulaContextAction] = [
                .init(id: "copy", title: "Copy", systemImage: "doc.on.doc")
            ]
            if capabilities.commentsDelete {
                items.append(.init(id: "delete", title: "Delete", systemImage: "trash", role: .destructive))
            }
            return items
        }
        var items: [ModulaContextAction] = [
            .init(id: "copy", title: "Copy", systemImage: "doc.on.doc")
        ]
        if capabilities.muteAuthor {
            items.append(.init(id: "mute-author", title: "Mute Author", systemImage: "speaker.slash"))
        }
        if capabilities.reportComment {
            items.append(.init(id: "report", title: "Report", systemImage: "exclamationmark.bubble", role: .destructive))
        }
        return items
    }
}


// MARK: - Post options (same visual language as tab-bar accessory Options Menu)

/// Shared post-options content for `Menu` / `contextMenu`.
/// Matches `ShellAccessoryHost.moreMenu`: native Liquid Glass card, accent-tinted SF Symbols.
/// Top level stays at 5–6 rows; everything else lives one level down in submenus.
/// Do not replace with a custom dark panel.
struct PostOptionsMenuContent: View {
    let post: SocialPost
    var ownership: PostOwnership
    var capabilities: PostBackendCapabilities = .production
    /// True only when the card that opened this menu supplied a
    /// translate hook, which it does only when a translation block
    /// really renders on that card or screen. The standard card, the
    /// action rail and the detail toolbar supply none, so they never
    /// offer a row that would do nothing. Until now the hook reached
    /// only the retired custom overlay, so no live menu offered
    /// Translate at all (PR 758 re-review audit).
    var canTranslate: Bool = false
    var onSelect: (String) -> Void

    private var handle: String? { post.author?.handle }
    private var isOwn: Bool { ownership.isOwn }
    private var rows: PostMenuRows { ownership.menuRows(capabilities: capabilities) }

    var body: some View {
        Menu {
            Button("Share via…", systemImage: "square.and.arrow.up") { onSelect("share") }
            Button("Copy link", systemImage: "link") { onSelect("copy-link") }
            Button("Send in message", systemImage: "paperplane") { onSelect("send-message") }
            if let text = post.text, !text.isEmpty {
                Button("Copy text", systemImage: "doc.on.doc") { onSelect("copy-text") }
                // Find 607: partial copy without a second long press
                // on the card. The sheet re-checks the audience.
                Button("Select text", systemImage: "selection.pin.in.out") { onSelect("select-text") }
            }
            if PostFirstLink.find(in: post.text) != nil {
                Button("Open link", systemImage: "safari") { onSelect("open-link") }
            }
        } label: {
            Label("Share", systemImage: "square.and.arrow.up")
        }

        if canTranslate {
            Button("Translate post", systemImage: "translate") { onSelect("translate") }
        }

        if !isOwn || capabilities.save {
            Menu {
                Button(post.saved ? "Remove from Saved" : "Save", systemImage: post.saved ? "bookmark.slash" : "bookmark") {
                    onSelect("save")
                }
                Button("Add to collection…", systemImage: "rectangle.stack.badge.plus") { onSelect("save-collection") }
            } label: {
                Label(post.saved ? "Saved" : "Save", systemImage: post.saved ? "bookmark.fill" : "bookmark")
            }
        }

        if isOwn {
            if rows.interactions {
                Button("Post interactions", systemImage: "chart.bar") { onSelect("interactions") }
            }
            // Primary alone: an acting, owned or page-Editor post has
            // no edit path the editor accepts, so it is offered none.
            if rows.edit {
                Button("Edit post", systemImage: "pencil") { onSelect("edit-post") }
            }
            if rows.delete {
                Section {
                    Button("Delete post", systemImage: "trash", role: .destructive) { onSelect("delete") }
                }
            }
        } else {
            if let handle {
                Menu {
                    Button("Follow", systemImage: "person.badge.plus") { onSelect("follow-author") }
                    if capabilities.muteAuthor {
                        Button("Mute", systemImage: "speaker.slash") { onSelect("mute-author") }
                    }
                    Button("Block", systemImage: "hand.raised", role: .destructive) { onSelect("block-author") }
                } label: {
                    Label("@\(handle)", systemImage: "person.crop.circle")
                }
            }
            // Find 164A: no "Not interested" submenu while the server
            // has no feed feedback to honour — just the honest hide.
            let feedback = PostFeedbackTruth.actionIDs(isOwn: false, capabilities: capabilities)
            if feedback.contains("not-interested") {
                Button("Not interested in this post", systemImage: "eye.slash") { onSelect("not-interested") }
            }
            if feedback.contains("hide") {
                Button("Hide post", systemImage: "rectangle.slash") { onSelect("hide") }
            }
            if capabilities.communityNotesCreate {
                Button("Add a Community Note", systemImage: "megaphone") { onSelect("community-note") }
            }
            // rows.report is the true-stranger standing (never a
            // managed post) with the capability on. No author gate:
            // the report targets the post itself, so a payload with
            // no author is still reportable, and the executor says
            // so out loud if the server refuses it.
            if rows.report {
                Section {
                    Menu {
                        Button("Report post", systemImage: "flag", role: .destructive) { onSelect("report") }
                        Button("Mark as spam", systemImage: "exclamationmark.octagon", role: .destructive) { onSelect("spam") }
                    } label: {
                        Label("Report", systemImage: "flag")
                    }
                }
            }
        }
    }
}

/// "…" control that opens the same native Options-style Menu as the tab-bar accessory.
struct PostOptionsMenuButton<Label: View>: View {
    let post: SocialPost
    var ownership: PostOwnership
    var capabilities: PostBackendCapabilities = .production
    var canTranslate: Bool = false
    var onSelect: (String) -> Void
    @ViewBuilder var label: () -> Label
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        Menu {
            PostOptionsMenuContent(
                post: post,
                ownership: ownership,
                capabilities: capabilities,
                canTranslate: canTranslate,
                onSelect: { id in
                    // Nested Menu dismiss can race; hop to next turn like other shell Menus.
                    DispatchQueue.main.async { onSelect(id) }
                }
            )
        } label: {
            label()
        }
        .menuStyle(.button)
        .menuOrder(.fixed)
        .buttonStyle(.plain)
        .accessibilityLabel("More actions")
        .accessibilityHint("Shows post options")
    }
}


// MARK: - Liquid Glass post menu (morphs out of its source)

/// What the glass menu can call back into on the card that opened it.
struct PostMenuHooks {
    var onSave: () -> Void
    var onShare: () -> Void
    /// Non-nil only when on-device translation applies to this post.
    var onTranslate: (() -> Void)? = nil
    /// Host-specific handling (Home's edit/delete); everything else runs in `PostMenuExecutor`.
    var onContextAction: ((ModulaContextAction) -> Void)? = nil
}

struct PostMenuRequest: Identifiable {
    let id = UUID()
    let post: SocialPost
    /// Resolved ownership, never a Bool: stranger rows and edit
    /// rows answer to different standings (see `PostOwnership`).
    let ownership: PostOwnership
    var isOwn: Bool { ownership.isOwn }
    /// Global rect the panel grows out of: the "…" button, the rail touch, or the long-press point.
    let anchor: CGRect
    let hooks: PostMenuHooks
}

/// Single presenter for the post menu, drawn once above the whole shell (`PostMenuHost`).
/// Sources call `present`, then `track`/`release` while the opening finger stays down.
@MainActor @Observable
final class PostMenuCenter {
    static let shared = PostMenuCenter()

    private(set) var request: PostMenuRequest?
    /// "<panel>.<item>" under the finger.
    private(set) var highlighted: String?
    private(set) var tracking = false
    /// Which panel's rows the finger can land on ("main" / "user").
    @ObservationIgnored var activePanel = "main"
    @ObservationIgnored var itemFrames: [String: CGRect] = [:]
    @ObservationIgnored var onRelease: ((String) -> Void)?
    /// Video scrub / speed long-press set this so the card's long-press doesn't also open the menu.
    @ObservationIgnored var suppressLongPressUntil = Date.distantPast

    var isPresented: Bool { request != nil }
    var longPressSuppressed: Bool { Date() < suppressLongPressUntil }

    func present(_ request: PostMenuRequest, tracking: Bool = false) {
        guard self.request == nil else { return }
        itemFrames = [:]
        activePanel = "main"
        highlighted = nil
        self.tracking = tracking
        self.request = request
        HapticEngine.shared.play(.contextOpen)
    }

    /// Finger moved (global coordinates). Highlight + tick when it crosses onto a new row.
    func track(_ point: CGPoint) {
        guard request != nil, tracking else { return }
        let prefix = activePanel + "."
        let hit = itemFrames.first { $0.key.hasPrefix(prefix) && $0.value.contains(point) }?.key
        if hit != highlighted {
            highlighted = hit
            if hit != nil { HapticEngine.shared.play(.selection) }
        }
    }

    /// Finger lifted: pick the highlighted row; otherwise the menu stays open for taps.
    func release() {
        guard tracking else { return }
        tracking = false
        guard let key = highlighted else { return }
        highlighted = nil
        let id = key.split(separator: ".", maxSplits: 1).last.map(String.init) ?? key
        onRelease?(id)
    }

    func clearHighlight() { highlighted = nil }

    func finishClose() {
        request = nil
        highlighted = nil
        tracking = false
        itemFrames = [:]
        onRelease = nil
    }
}

/// Mount once at the root, above tabs and chrome.
struct PostMenuHost: View {
    /// Native Options-style Menu/contextMenu only — no custom dark morph overlay.
    var body: some View { EmptyView() }
}

private enum PostMenuStage: Equatable { case main, user, confirmReport, confirmBlock, confirmDelete }

private struct PostMenuOverlay: View {
    let request: PostMenuRequest
    let center: PostMenuCenter

    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency
    @State private var progress: CGFloat = 0
    @State private var contentShown = false
    @State private var backdropShown = false
    @State private var stage: PostMenuStage = .main
    @State private var mainSize: CGSize = .zero
    @State private var userSize: CGSize = .zero
    @State private var dragOffset: CGSize = .zero
    @State private var closing = false
    @State private var dwell: Task<Void, Never>?
    @Namespace private var highlightSpace
    @AccessibilityFocusState private var focused: Bool

    private var calm: Bool { ModulaEffectGate.reduceMotion(systemReduceMotion) }
    private var opaque: Bool { systemReduceTransparency || app.appearance.contrastTransparency == .reduceTransparency }
    private let panelWidth: CGFloat = 292
    private var handle: String? { request.post.author?.handle }

    var body: some View {
        GeometryReader { geo in
            let origin = geo.frame(in: .global).origin
            let anchor = request.anchor.offsetBy(dx: -origin.x, dy: -origin.y)
            let target = targetRect(anchor: anchor, height: mainSize.height, bounds: geo.size)
            let p: CGFloat = calm ? 1 : progress
            let morph = Self.lerp(anchor, target, p)
            let radius = Self.lerp(min(anchor.width, anchor.height) / 2, 28, p)
            ZStack(alignment: .topLeading) {
                backdrop
                // Glass body: starts as the source's shape and grows into the panel.
                glassShape(radius: radius)
                    .frame(width: max(morph.width, 1), height: max(morph.height, 1))
                    .position(x: morph.midX, y: morph.midY)
                    .offset(dragOffset)
                    .opacity(calm ? (contentShown ? 1 : 0) : 1)
                mainContent
                    .frame(width: target.width)
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { measured($0) }
                    .scaleEffect(calm ? 1 : Self.lerp(0.86, 1, p), anchor: Self.unit(of: anchor, in: target))
                    .opacity(contentShown ? (stage == .user ? 0.4 : 1) : 0)
                    .blur(radius: stage == .user && !calm ? 1.5 : 0)
                    .frame(width: max(morph.width, 1), height: max(morph.height, 1), alignment: Self.alignment(anchor: anchor, target: target))
                    .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                    .position(x: morph.midX, y: morph.midY)
                    .offset(dragOffset)
                    .allowsHitTesting(stage != .user)
                if stage == .user {
                    userPanel
                        .frame(width: target.width)
                        .fixedSize(horizontal: false, vertical: true)
                        .onGeometryChange(for: CGSize.self) { $0.size } action: { userSize = $0 }
                        .background(glassShape(radius: 26))
                        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                        .shadow(color: .black.opacity(0.35), radius: 24, y: 12)
                        .position(userPosition(target: target, bounds: geo.size))
                        .offset(dragOffset)
                        .transition(calm ? .opacity : .asymmetric(
                            insertion: .scale(scale: 0.6, anchor: .top).combined(with: .opacity).combined(with: .offset(y: -40)),
                            removal: .scale(scale: 0.8, anchor: .top).combined(with: .opacity)
                        ))
                }
            }
            .simultaneousGesture(swipeToDismiss)
        }
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        .animation(calm ? .easeOut(duration: 0.15) : .snappy(duration: 0.16), value: center.highlighted)
        .onAppear {
            center.onRelease = { id in select(id) }
            withAnimation(.easeOut(duration: 0.2)) { backdropShown = true }
        }
        .onChange(of: center.highlighted) { _, key in
            // Dwell on @handle while dragging to open the nested panel.
            dwell?.cancel()
            guard key == "main.handle" else { return }
            dwell = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(420))
                guard !Task.isCancelled, center.highlighted == "main.handle" else { return }
                select("handle")
            }
        }
        .onChange(of: stage) { _, newStage in
            center.activePanel = newStage == .user ? "user" : "main"
            center.clearHighlight()
        }
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { close() }
    }

    // MARK: Pieces

    private var backdrop: some View {
        ZStack {
            if opaque {
                Color.black.opacity(0.5)
            } else {
                Rectangle().fill(.ultraThinMaterial)
                Color.black.opacity(0.22)
            }
        }
        .opacity(backdropShown ? 1 : 0)
        .contentShape(Rectangle())
        .onTapGesture { close() }
        .accessibilityLabel("Dismiss menu")
        .accessibilityAddTraits(.isButton)
    }

    @ViewBuilder
    private func glassShape(radius: CGFloat) -> some View {
        // Target: dark frosted Liquid Glass (never the light system Menu material).
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        if opaque {
            shape.fill(Color(white: 0.11))
                .overlay(shape.strokeBorder(.white.opacity(0.14), lineWidth: 0.6))
        } else {
            ZStack {
                shape.fill(.ultraThinMaterial)
                shape.fill(
                    LinearGradient(
                        colors: [Color(white: 0.14).opacity(0.92), Color(white: 0.08).opacity(0.88)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                shape.fill(
                    LinearGradient(
                        colors: [.white.opacity(0.10), .clear],
                        startPoint: .top,
                        endPoint: UnitPoint(x: 0.5, y: 0.35)
                    )
                )
            }
            .clipShape(shape)
            .overlay(shape.strokeBorder(.white.opacity(0.16), lineWidth: 0.6))
            .shadow(color: .black.opacity(0.45), radius: 32, y: 16)
        }
    }

    @ViewBuilder
    private var mainContent: some View {
        switch stage {
        case .main, .user: mainItems
        case .confirmReport: reportConfirm
        case .confirmBlock: blockConfirm
        case .confirmDelete: deleteConfirm
        }
    }

    private var caps: PostBackendCapabilities { app.postActions.capabilities }

    private var mainItems: some View {
        VStack(alignment: .leading, spacing: 0) {
            quickTiles
                .padding(.horizontal, 10)
                .padding(.top, 10)
                .padding(.bottom, ModulaSpacing.hairline)
                .zIndex(1)
            // Soft top fade under the tile row (X progressive-blur feel).
            ZStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 0) {
                    // P16 (§5.3 point 3, §6.3): render in the ready,
                    // cloud-opt-in-required and not-born states alike.
                    // Tapping opens the Ask sheet, which shows the
                    // conversation when ready and otherwise the honest
                    // state — the opt-in explanation with its one-tap
                    // enable, or the Genesis entry. Genuinely
                    // unavailable states render no row.
                    if InFeedAssistantCenter.shared.showsEntryPoint { row("ask-moliboo", InFeedAssistantCenter.shared.entryPointLabel, "sparkles") }
                    if let text = request.post.text, !text.isEmpty {
                        row("copy-text", "Copy text", "doc.on.doc")
                        row("select-text", "Select text", "selection.pin.in.out")
                    }
                    if PostFirstLink.find(in: request.post.text) != nil { row("open-link", "Open link", "safari") }
                    if request.isOwn {
                        let rows = request.ownership.menuRows(capabilities: caps)
                        if rows.interactions { row("interactions", "View Post Interactions", "chart.bar") }
                        if request.hooks.onTranslate != nil { row("translate", "Translate post", "translate") }
                        if rows.edit { row("edit-post", "Edit post", "pencil") }
                        if rows.delete { row("delete", "Delete post", "trash", destructive: true) }
                    } else {
                        // Notes-style short list: no drill-in chevrons; author actions inline.
                        // Find 164A: gated like every other menu.
                        if PostFeedbackTruth.actionIDs(isOwn: false, capabilities: caps).contains("not-interested") {
                            row("not-interested", "Not interested", "eye.slash")
                        }
                        if let handle {
                            row("follow-author", "Follow @\(handle)", "person.badge.plus")
                            if caps.muteAuthor { row("mute-author", "Mute @\(handle)", "speaker.slash") }
                        }
                        if PostFeedbackTruth.actionIDs(isOwn: false, capabilities: caps).contains("hide") {
                            row("hide", "Hide post", "rectangle.slash")
                        }
                        ForEach(PostMuteCandidates.tags(in: request.post.text, muted: app.home.mutedWords), id: \.self) { tag in
                            row("mute-word:\(tag)", "Mute \(tag)", "text.badge.minus")
                        }
                        // Find 401: rest the exact hashtag for 24 hours,
                        // For You and Explore only. The tag on the post is
                        // the whole reason; nothing is inferred.
                        ForEach(PostMuteCandidates.tags(in: request.post.text, muted: []), id: \.self) { tag in
                            row("rest-topic:\(tag)", "Rest \(tag) for 24 hours", "moon.zzz")
                        }
                        // Find 407: reposts only, never the identity.
                        if let handle, !app.actingActor.isActingAsNonPrimary {
                            row("quiet-reposts", "Quiet reposts from @\(handle)", "arrow.2.squarepath")
                        }
                        if caps.likesList || caps.reactionsList || caps.reactionsSummary { row("interactions", "View Post Interactions", "chart.bar") }
                        if handle != nil { row("block-author", "Block", "nosign", destructive: true) }
                        if request.ownership.menuRows(capabilities: caps).report {
                            row("report", "Report post", "flag", destructive: true)
                        }
                    }
                }
                LinearGradient(colors: [Color.black.opacity(0.35), .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: 18)
                    .allowsHitTesting(false)
            }
        }
        .padding(.bottom, 10)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Post actions")
    }

    private var quickTiles: some View {
        HStack(spacing: 6) {
            // Three icon actions, like the profile's Notes-style menu.
            tile("share", "Share", "square.and.arrow.up")
            if caps.save {
                tile("save", request.post.saved ? "Saved" : "Save", request.post.saved ? "bookmark.fill" : "bookmark")
            }
            tile("copy-link", "Copy Link", "link")
        }
    }

    private var userPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { select("user-back") } label: {
                HStack {
                    Text("@\(handle ?? "")").font(.headline)
                    Spacer()
                    Image(systemName: "chevron.down").font(.subheadline.weight(.semibold))
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 20)
                .frame(minHeight: 56)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Back to post actions")
            Divider().overlay(.white.opacity(0.14)).padding(.horizontal, ModulaLayout.contentInset)
            row("follow-author", "Follow", "person.badge.plus", panel: "user")
            if caps.muteAuthor { row("mute-author", "Mute", "speaker.slash", panel: "user") }
            row("block-author", "Block", "nosign", destructive: true, panel: "user")
        }
        .padding(.bottom, ModulaSpacing.xs)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Actions for @\(handle ?? "author")")
    }

    private var reportConfirm: some View {
        VStack(alignment: .leading, spacing: 0) {
            confirmHeader(symbol: "flag.fill", title: "Report post", message: "Why are you reporting this? @\(handle ?? "the author") won’t be told who reported it.")
            ForEach(Self.reportReasons, id: \.0) { reason in
                row("report:\(reason.0)", reason.1, nil)
            }
            row("cancel", "Cancel", nil, emphasized: true)
        }
        .padding(.bottom, ModulaSpacing.xs)
    }

    private var blockConfirm: some View {
        VStack(alignment: .leading, spacing: 0) {
            confirmHeader(symbol: "nosign", title: "Block @\(handle ?? "author")?", message: "They won’t be able to follow you or see your posts, and you won’t see theirs.")
            row("block-confirmed", "Block", "nosign", destructive: true)
            row("cancel", "Cancel", nil, emphasized: true)
        }
        .padding(.bottom, ModulaSpacing.xs)
    }

    private var deleteConfirm: some View {
        VStack(alignment: .leading, spacing: 0) {
            confirmHeader(symbol: "trash.fill", title: "Delete post?", message: "This can’t be undone.")
            row("delete-confirmed", "Delete", "trash", destructive: true)
            row("cancel", "Cancel", nil, emphasized: true)
        }
        .padding(.bottom, ModulaSpacing.xs)
    }

    private func confirmHeader(symbol: String, title: String, message: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: symbol)
                .font(.title3)
                .foregroundStyle(Color.red)
                .symbolEffect(.bounce, value: calm ? .main : stage)
            Text(title).font(.headline).foregroundStyle(.primary)
            Text(message).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 20)
        .padding(.top, ModulaLayout.contentInset)
        .padding(.bottom, ModulaSpacing.xs)
        .accessibilityElement(children: .combine)
    }

    /// Only categories the server accepts. This panel used to offer
    /// hate / misinformation / violence, every one refused with
    /// VALIDATION_FAILED; it is not mounted today, and it must not
    /// come back carrying rows that cannot work.
    static let reportReasons: [(String, String)] =
        ModulaReportCategory.allCases.map { ($0.rawValue, $0.title) }

    private func row(_ id: String, _ title: String, _ symbol: String?, destructive: Bool = false, trailing: String? = nil, emphasized: Bool = false, panel: String = "main") -> some View {
        let key = "\(panel).\(id)"
        let lit = center.highlighted == key
        return Button { select(id) } label: {
            HStack(spacing: 14) {
                if let symbol {
                    Image(systemName: symbol)
                        .font(.system(size: 19))
                        .frame(width: 26)
                        .symbolEffect(.bounce, value: calm ? false : lit)
                }
                Text(title)
                    .font(emphasized ? .body.weight(.semibold) : .body)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                if let trailing {
                    Image(systemName: trailing).font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                }
            }
            .foregroundStyle(destructive ? Color(red: 1, green: 0.33, blue: 0.3) : Color.primary)
            .padding(.horizontal, 20)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .contentShape(Rectangle())
            .background {
                if lit {
                    RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous)
                        .fill(.white.opacity(0.14))
                        .padding(.horizontal, ModulaSpacing.xs)
                        .matchedGeometryEffect(id: "highlight", in: highlightSpace)
                }
            }
        }
        .buttonStyle(PostMenuRowStyle())
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { center.itemFrames[key] = $0 }
        .onDisappear { center.itemFrames[key] = nil }
        .accessibilityLabel(title)
        .accessibilityAddTraits(lit ? .isSelected : [])
    }

    private func tile(_ id: String, _ title: String, _ symbol: String) -> some View {
        let key = "main.\(id)"
        let lit = center.highlighted == key
        return Button { select(id) } label: {
            VStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 18, weight: .medium))
                    .contentTransition(calm ? .identity : .symbolEffect(.replace))
                    .symbolEffect(.bounce, value: calm ? false : lit)
                Text(title)
                    .font(.caption2.weight(.medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity, minHeight: 58)
            .background(
                RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous)
                    .fill(.white.opacity(lit ? 0.22 : 0.10))
                    .overlay(
                        RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous)
                            .strokeBorder(.white.opacity(0.12), lineWidth: 0.5)
                    )
            )
            .scaleEffect(lit && !calm ? 1.06 : 1)
            .contentShape(RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous))
        }
        .buttonStyle(PostMenuRowStyle())
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { center.itemFrames[key] = $0 }
        .onDisappear { center.itemFrames[key] = nil }
        .accessibilityLabel(title)
    }

    // MARK: Behaviour

    private func select(_ id: String) {
        dwell?.cancel()
        let spring: Animation? = calm ? .easeOut(duration: 0.15) : .spring(response: 0.34, dampingFraction: 0.82)
        switch id {
        case "handle":
            HapticEngine.shared.play(.contextOpen)
            withAnimation(spring) { stage = .user }
        case "user-back":
            HapticEngine.shared.play(.selection)
            withAnimation(spring) { stage = .main }
        case "report":
            HapticEngine.shared.play(.warning)
            withAnimation(spring) { stage = .confirmReport }
        case "block-author":
            HapticEngine.shared.play(.warning)
            withAnimation(spring) { stage = .confirmBlock }
        case "delete":
            HapticEngine.shared.play(.warning)
            withAnimation(spring) { stage = .confirmDelete }
        case "cancel":
            HapticEngine.shared.play(.selection)
            withAnimation(spring) { stage = .main }
        default:
            HapticEngine.shared.play(id.hasPrefix("report:") || id == "block-confirmed" || id == "delete-confirmed" ? .warning : .confirmation)
            let request = request
            let app = app
            close { PostMenuExecutor.run(id, request: request, app: app) }
        }
    }

    private func close(then action: (() -> Void)? = nil) {
        guard !closing else { return }
        closing = true
        dwell?.cancel()
        withAnimation(calm ? .easeOut(duration: 0.15) : .spring(response: 0.3, dampingFraction: 0.9)) {
            progress = 0
            contentShown = false
            backdropShown = false
            dragOffset = .zero
            if stage == .user { stage = .main }
        } completion: {
            center.finishClose()
            action?()
        }
    }

    private func measured(_ size: CGSize) {
        let first = mainSize == .zero
        if first {
            mainSize = size
            // Grow out of the source once we know the panel's real height.
            Task { @MainActor in
                withAnimation(calm ? .easeOut(duration: 0.18) : .spring(response: 0.42, dampingFraction: 0.8)) { progress = 1 }
                withAnimation(calm ? .easeOut(duration: 0.18) : .easeOut(duration: 0.2).delay(0.06)) { contentShown = true }
                focused = true
            }
        } else {
            withAnimation(calm ? nil : .spring(response: 0.34, dampingFraction: 0.85)) { mainSize = size }
        }
    }

    private var swipeToDismiss: some Gesture {
        DragGesture(minimumDistance: 14)
            .onChanged { value in
                guard !center.tracking, !closing else { return }
                dragOffset = CGSize(width: value.translation.width * 0.25, height: value.translation.height * 0.45)
            }
            .onEnded { value in
                guard !center.tracking, !closing else { return }
                if abs(value.translation.height) > 70 || abs(value.translation.width) > 90
                    || abs(value.predictedEndTranslation.height) > 220 {
                    close()
                } else {
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { dragOffset = .zero }
                }
            }
    }

    // MARK: Geometry

    private func targetRect(anchor: CGRect, height: CGFloat, bounds: CGSize) -> CGRect {
        let insets = Self.windowInsets
        let width = min(panelWidth, bounds.width - 24)
        let margin: CGFloat = 12
        var x = anchor.midX > bounds.width / 2 ? anchor.maxX - width + 4 : anchor.minX - 4
        x = min(max(x, margin), bounds.width - width - margin)
        let top = insets.top + 8
        let bottom = bounds.height - insets.bottom - 8
        let y: CGFloat
        if anchor.maxY + 8 + height <= bottom {
            y = anchor.maxY + 8
        } else if anchor.minY - 8 - height >= top {
            y = anchor.minY - 8 - height
        } else {
            y = max(top, bottom - height)
        }
        return CGRect(x: x, y: y, width: width, height: max(height, 1))
    }

    private func userPosition(target: CGRect, bounds: CGSize) -> CGPoint {
        let insets = Self.windowInsets
        let height = max(userSize.height, 1)
        let width = target.width
        let x = min(max(target.minX - 10, 12), bounds.width - width - 12) + width / 2
        var maxY = target.maxY + 16
        maxY = min(maxY, bounds.height - insets.bottom - 8)
        let y = max(insets.top + 8 + height / 2, maxY - height / 2)
        return CGPoint(x: x, y: y)
    }

    private static var windowInsets: UIEdgeInsets {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        return scene?.keyWindow?.safeAreaInsets ?? UIEdgeInsets(top: 59, left: 0, bottom: 34, right: 0)
    }

    private static func lerp(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }

    private static func lerp(_ a: CGRect, _ b: CGRect, _ t: CGFloat) -> CGRect {
        CGRect(x: lerp(a.minX, b.minX, t), y: lerp(a.minY, b.minY, t), width: lerp(a.width, b.width, t), height: lerp(a.height, b.height, t))
    }

    private static func unit(of anchor: CGRect, in target: CGRect) -> UnitPoint {
        guard target.width > 0, target.height > 0 else { return .center }
        return UnitPoint(
            x: min(max((anchor.midX - target.minX) / target.width, 0), 1),
            y: min(max((anchor.midY - target.minY) / target.height, 0), 1)
        )
    }

    private static func alignment(anchor: CGRect, target: CGRect) -> Alignment {
        let horizontal: HorizontalAlignment = anchor.midX > target.midX ? .trailing : .leading
        let vertical: VerticalAlignment = anchor.midY > target.midY ? .bottom : .top
        return Alignment(horizontal: horizontal, vertical: vertical)
    }
}

private struct PostMenuRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous)
                    .fill(.white.opacity(configuration.isPressed ? 0.12 : 0))
                    .padding(.horizontal, ModulaSpacing.xs)
            )
    }
}

/// Runs a picked menu item. Uses existing endpoints only; anything the server lacks is a toast.
@MainActor
enum PostMenuExecutor {
    static func run(_ id: String, request: PostMenuRequest, app: AppEnvironment) {
        let post = request.post
        let hooks = request.hooks
        // The rows already gate these; the executor refuses them
        // too, so a stale or hand-built request can never report a
        // managed post or open an editor that will refuse it.
        let strangerOnly = id == "report" || id == "spam" || id.hasPrefix("report:")
            || id == "follow-author" || id == "mute-author" || id == "quiet-reposts"
            || id == "block-author" || id == "block-confirmed"
        if strangerOnly, request.ownership != .other { return }
        if (id == "edit-post" || id == "delete" || id == "delete-confirmed"),
           !request.ownership.canEditOrDelete { return }
        switch id {
        case "ask-moliboo":
            InFeedAssistantCenter.shared.ask(post: post)
        case "share":
            hooks.onShare()
        case "copy-link":
            PostSharing.copyLink(post, app: app)
        case let value where value.hasPrefix("react:"):
            let reaction = SocialReaction(parsing: String(value.dropFirst("react:".count)))
            let current = app.posts.resolved(post)
            let active = current.viewerReaction ?? (current.liked ? .like : nil)
            let next: SocialReaction? = active == reaction ? nil : reaction
            // A paused menu reaction gets the explanation, never
            // the mascot hearts or the like haptic texture.
            if next != nil, app.actingActor.celebrateEngagement(.like) {
                ModulaHapticTexture.play(.like)
            }
            Task {
                await app.postActions.setReaction(current, reaction: next)
                app.home.syncVisibleEngagement()
            }
        case "open-link":
            // First web link in the post, in the Modula browser (or natively for Modula links).
            if let url = PostFirstLink.find(in: post.text) { ModulaLinkRouter.open(url, source: nil) }
        case "copy-text":
            // Content export takes the same checked gate as a link, and
            // copies the server copy, not a stale local one.
            PostSharing.ifPublic(post, app: app) { server in
                // Find 607: the body as it reads, alone. The raw
                // source carried markup markers and the hidden words
                // of an unrevealed spoiler; neither is copied now.
                guard let body = ModulaSelectableBody.post(server.text) else { return }
                UIPasteboard.general.string = body
                HapticEngine.shared.play(.success)
                app.navigation.flash("Text copied", symbol: "doc.on.doc")
            }
        case "select-text":
            // Only the id travels. The sheet re-reads and re-checks
            // the post itself, so no cached or restricted words are
            // ever handed to a selectable region.
            // Through the central sheet queue, never a sheet-item swap.
            app.navigation.present(.postTextSelection(postID: post.id))
        case "send-message":
            // The shared sheet is the real send path (people, In-Mail,
            // copy) and it checks the audience first; no link is copied
            // into a draft on trust.
            PostSharing.presentSheet(postID: post.id, known: post, app: app)
        case "save":
            hooks.onSave()
        case "save-collection":
            app.navigation.presented = .collectionPicker(postID: post.id)
        case "translate":
            hooks.onTranslate?()
        case let value where value.hasPrefix("mute-word:"):
            let word = String(value.dropFirst("mute-word:".count))
            app.home.setMutedWords(app.home.mutedWords + [word])
            HapticEngine.shared.play(.success)
            app.navigation.flash("Muted \(word). Undo in Settings › Muted Words", symbol: "text.badge.minus")
        case let value where value.hasPrefix("rest-topic:"):
            // Find 401. Server-owned and reversible: Undo wakes it, and the
            // Quiet list in Feeds reviews it. Following is never touched.
            let tag = String(value.dropFirst("rest-topic:".count))
            let repository = QuietRegistryRepository(client: app.client)
            Task {
                do {
                    try await repository.rest(tag: tag)
                    HapticEngine.shared.play(.success)
                    app.navigation.flash("\(tag) is resting for 24 hours in For You and Explore", symbol: "moon.zzz", actionTitle: "Undo") {
                        Task { try? await repository.wake(tag: tag.hasPrefix("#") ? String(tag.dropFirst()) : tag) }
                    }
                } catch {
                    app.navigation.flash("That topic could not rest. Nothing was changed.", symbol: "moon.zzz")
                }
            }
        case "quiet-reposts":
            // Find 407. Reposts never enter a Modula feed; this stops new
            // repost notifications from this identity. Posts and quotes stay.
            guard let author = post.author, !app.actingActor.isActingAsNonPrimary else { return }
            let repository = QuietRegistryRepository(client: app.client)
            Task {
                do {
                    try await repository.quietReposts(identityID: author.id)
                    HapticEngine.shared.play(.success)
                    app.navigation.flash("Repost notifications from @\(author.handle) are quiet. Their posts stay.", symbol: "arrow.2.squarepath", actionTitle: "Undo") {
                        Task { try? await repository.unquietReposts(identityID: author.id) }
                    }
                } catch {
                    app.navigation.flash("Those reposts could not be quieted. Nothing was changed.", symbol: "arrow.2.squarepath")
                }
            }
        case "interactions":
            let caps = app.postActions.capabilities
            if caps.reactionsList || caps.reactionsSummary {
                app.navigation.present(.postReactions(postID: post.id))
            } else {
                app.navigation.flash("Post interactions aren’t available on this server yet", symbol: "chart.bar")
            }
        case "community-note":
            // P15: open the composer when the server supports it; otherwise the
            // honest placeholder until Greenfield ships notes (migration 152).
            if app.postActions.capabilities.communityNotesCreate {
                app.navigation.presented = .communityNoteComposer(postID: post.id)
            } else {
                app.navigation.flash("Community Notes aren’t available on this server yet", symbol: "megaphone")
            }
        case "hide", "not-interested":
            // Find 164A: until the server honours feedback, either id
            // is only this in-memory hide, and the copy says so.
            hide(post, app: app)
            flashUndo(PostFeedbackTruth.postHiddenForNow, post: post, app: app)
        case "report", "spam":
            reportAction(id, post: post, ownership: request.ownership, app: app)
        case let value where value.hasPrefix("report:"):
            reportAction(value, post: post, ownership: request.ownership, app: app)
        case "follow-author":
            guard let author = post.author else { return }
            Task {
                if await app.profile.follow(profileID: author.id, handle: author.handle) {
                    HapticEngine.shared.play(.followComplete)
                    app.navigation.flash("Following @\(author.handle)", symbol: "person.badge.plus")
                }
            }
        case "mute-author":
            guard let author = post.author else { return }
            Task {
                if await app.profile.mute(profileID: author.id) {
                    app.navigation.flash("Muted @\(author.handle)", symbol: "speaker.slash")
                }
            }
        case "block-author":
            // Native Menu has no multi-stage confirm; block immediately with toast.
            fallthrough
        case "block-confirmed":
            guard let author = post.author else { return }
            Task {
                if await app.profile.block(profileID: author.id) {
                    hide(post, app: app)
                    app.navigation.flash("Blocked @\(author.handle)", symbol: "nosign")
                }
            }
        case "edit-post":
            if let host = hooks.onContextAction {
                host(ModulaContextAction(id: "edit-post", title: "Edit post"))
            } else {
                app.navigation.open(.post(post.id, .edit))
            }
        case "delete":
            fallthrough
        case "delete-confirmed":
            if let host = hooks.onContextAction {
                host(ModulaContextAction(id: "delete", title: "Delete post", role: .destructive))
            } else {
                Task {
                    if await app.postActions.deletePost(post) { app.home.syncVisibleEngagement() }
                }
            }
        default:
            break
        }
    }

    private static func hide(_ post: SocialPost, app: AppEnvironment) {
        app.postActions.hideLocally(post)
        app.home.syncVisibleEngagement()
    }

    /// Round 58: the local-hide toast offers Undo.
    private static func flashUndo(_ message: String, post: SocialPost, app: AppEnvironment) {
        app.navigation.flash(message, symbol: "eye.slash", actionTitle: "Undo") {
            app.postActions.unhideLocally(post)
            app.home.syncVisibleEngagement()
        }
    }

    /// The one post-report route, for the live menu and for every
    /// host handed a data-menu action (the standard card's VoiceOver
    /// actions reach Home, the identity screen, post detail and the
    /// shared feed card). Those hosts used to drop "spam" -- and post
    /// detail dropped "report" too -- into `default`, so turning the
    /// capability on would have drawn fake controls. Returns false
    /// only when the id is not a report, so a host can fall through.
    @discardableResult
    static func reportAction(
        _ id: String,
        post: SocialPost,
        ownership: PostOwnership,
        app: AppEnvironment,
        onSuccess: (@MainActor () -> Void)? = nil
    ) -> Bool {
        guard let category = ModulaReportCategory.postAction(id) else { return false }
        report(post, category: category, ownership: ownership, app: app, onSuccess: onSuccess)
        return true
    }

    /// Sends the report against the post itself, hides it here only
    /// once the server has it, and says plainly when it could not be
    /// sent. A managed post is refused here as well as in the rows,
    /// so a stale or hand-built action can never report your own.
    static func report(
        _ post: SocialPost,
        category: ModulaReportCategory,
        ownership: PostOwnership,
        app: AppEnvironment,
        onSuccess: (@MainActor () -> Void)? = nil
    ) {
        guard ownership == .other, app.postActions.capabilities.reportPost else { return }
        Task {
            if await app.postActions.reportPost(post, category: category) {
                hide(post, app: app)
                app.navigation.flash(category == .spam ? "Marked as spam" : "Thanks, report sent",
                                     symbol: "checkmark.shield")
                onSuccess?()
            } else {
                app.navigation.flash("That report could not be sent. Nothing was changed.", symbol: "flag")
            }
        }
    }
}

// MARK: - Menu sources

/// Compatibility wrapper: same entry API as before, but opens the native Options-style Menu
/// (tab-bar accessory visual language) instead of the custom dark morph panel.
struct PostMenuButton<Label: View>: View {
    var makeRequest: (CGRect) -> PostMenuRequest
    @ViewBuilder var label: () -> Label
    @Environment(AppEnvironment.self) private var app
    /// Speed: a plain reference box, not @State. Writing @State here on every scroll frame
    /// re-rendered every visible row's menu button while scrolling.
    @State private var frameBox = ModulaFrameBox()
    @Environment(\.modulaPostSwipeRasterising) private var rasterising

    var body: some View {
        if rasterising {
            // The swipe's layer effect is capturing this card, and a
            // native Menu cannot draw into a filtered layer -- Apple
            // placeholders it yellow. The label itself is SwiftUI, so
            // the same ellipsis in the same frame rides the warp, and
            // the live Menu returns with the spring's completion. Not
            // a control for these few hundred milliseconds, so
            // VoiceOver is not offered one; the card's own actions
            // stay where they were.
            label()
                .accessibilityHidden(true)
        } else {
            let request = makeRequest(CGRect(x: 0, y: 0, width: 44, height: 44))
            PostOptionsMenuButton(
                post: request.post,
                ownership: request.ownership,
                capabilities: app.postActions.capabilities,
                canTranslate: request.hooks.onTranslate != nil,
                onSelect: { id in
                    // Anchor from the latest frame at selection time.
                    let anchor = frameBox.frame == .zero ? CGRect(x: 0, y: 0, width: 44, height: 44) : frameBox.frame
                    PostMenuExecutor.run(id, request: makeRequest(anchor), app: app)
                },
                label: label
            )
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frameBox.frame = $0 }
        }
    }
}

/// Long-press uses the system context menu — same Liquid Glass card language as the
/// tab-bar accessory Options Menu (not a custom dark panel).
///
/// Apply this only to post body / card chrome. Never wrap the reaction (like) control:
/// that control owns long-press for the emoji picker via `exclusiveReactionLongPress`.
struct PostMenuLongPress: ViewModifier {
    var enabled: Bool = true
    /// Round 62: which feed card the preview renders (the same component the feed shows).
    var previewStyle: PostCardStyle = .standard
    var makeRequest: (CGRect) -> PostMenuRequest
    @Environment(AppEnvironment.self) private var app
    @Environment(\.colorScheme) private var scheme
    /// Width of the card chrome, read when the menu opens (a box: no re-render on scroll).
    @State private var widthBox = ModulaFrameBox()

    func body(content: Content) -> some View {
        let sample = makeRequest(.zero)
        let caps = app.postActions.capabilities
        let run: (String) -> Void = { id in
            DispatchQueue.main.async {
                PostMenuExecutor.run(id, request: makeRequest(.zero), app: app)
            }
        }
        // Attach the system preview only while this chrome should own long-press.
        // Gating items inside an always-on `contextMenu` still lifts the preview.
        if enabled {
            content.contextMenu {
                if caps.like {
                    PostReactionPalette(
                        current: sample.post.viewerReaction ?? (sample.post.liked ? .like : nil),
                        reactions: caps.multiReactions ? SocialReaction.allCases : [.like],
                        onSelect: run
                    )
                }
                PostOptionsMenuContent(
                    post: sample.post,
                    ownership: sample.ownership,
                    capabilities: caps,
                    canTranslate: sample.hooks.onTranslate != nil,
                    onSelect: run
                )
            } preview: {
                // Round 62: the SAME post card the feed renders (title, media, header, footer, "…"),
                // non-interactive, on the feed's own background. Reuses the cached resolved post.
                PostMenuPreviewCard(
                    post: app.posts.resolved(sample.post),
                    ownership: sample.ownership,
                    style: previewStyle,
                    width: widthBox.frame.width > 0 ? widthBox.frame.width : PostMenuPreviewCard.fallbackWidth,
                    background: ModulaPalette.resolve(app.appearance, scheme: scheme).canvas
                )
                .environment(app)
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { widthBox.frame.size.width = $0 }
        } else {
            content
        }
    }
}

/// Horizontal reaction row at the top of the long-press menu. Uses the system palette
/// style so drag-to-select works like any other menu item.
struct PostReactionPalette: View {
    var current: SocialReaction?
    var reactions: [SocialReaction]
    var onSelect: (String) -> Void

    var body: some View {
        ControlGroup {
            ForEach(reactions, id: \.self) { reaction in
                Button {
                    onSelect("react:\(reaction.rawValue)")
                } label: {
                    Label(
                        current == reaction ? "Remove \(reaction.accessibilityName)" : reaction.accessibilityName,
                        systemImage: current == reaction ? "checkmark.circle.fill" : reaction.systemImage
                    )
                }
            }
        }
        .controlGroupStyle(.palette)
    }
}

/// Round 62: the long-press preview IS the feed card: `PostCard` in its feed style with no-op
/// actions and hit-testing off (the old `PostLivePreview` copy dropped the title, media and
/// footer and sat on a tinted slab). No video coordinator, so videos show their poster frame.
struct PostMenuPreviewCard: View {
    let post: SocialPost
    var ownership: PostOwnership
    var style: PostCardStyle
    var width: CGFloat
    var background: Color

    @MainActor static var fallbackWidth: CGFloat { UIScreen.main.bounds.width - 2 * ModulaLayout.contentInset }

    var body: some View {
        // AnyView: keeps the preview host's root type shallow (same stack-depth guard as Profile).
        AnyView(PostCard(
            post: post,
            ownership: ownership,
            onOpenPost: {}, onOpenAuthor: {}, onLike: {}, onComment: {}, onRepost: {}, onSave: {},
            style: style
        ))
        .padding(.horizontal, style == .standard ? ModulaSpacing.sm : 0)
        .frame(width: width)
        .background(background)
        .allowsHitTesting(false)
        .accessibilityElement(children: .combine)
    }
}

extension View {
    func postMenuLongPress(enabled: Bool = true, previewStyle: PostCardStyle = .standard,
                           makeRequest: @escaping (CGRect) -> PostMenuRequest) -> some View {
        modifier(PostMenuLongPress(enabled: enabled, previewStyle: previewStyle, makeRequest: makeRequest))
    }

    /// Press-and-hold on the like control: opens the reaction picker and never the post preview.
    func exclusiveReactionLongPress(perform: @escaping () -> Void) -> some View {
        gesture(
            ExclusiveReactionLongPress {
                PostMenuCenter.shared.suppressLongPressUntil = Date().addingTimeInterval(1.2)
                perform()
            }
        )
    }
}

/// UIKit long-press on the reaction control. Parent `contextMenu` preview recognizers
/// must wait for this to fail, so a hold on Like opens reactions instead of the post sheet.
struct ExclusiveReactionLongPress: UIGestureRecognizerRepresentable {
    var cancelsTouches = true
    var onBegan: () -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator(onBegan: onBegan)
    }

    func makeUIGestureRecognizer(context: Context) -> ExclusiveReactionRecognizer {
        let press = ExclusiveReactionRecognizer(target: nil, action: nil)
        press.minimumPressDuration = PostGestureThresholds.reactionLongPressDuration
        press.allowableMovement = 24
        press.cancelsTouchesInView = cancelsTouches
        press.delegate = context.coordinator
        return press
    }

    func updateUIGestureRecognizer(_ recognizer: ExclusiveReactionRecognizer, context: Context) {
        context.coordinator.onBegan = onBegan
        recognizer.minimumPressDuration = PostGestureThresholds.reactionLongPressDuration
        recognizer.cancelsTouchesInView = cancelsTouches
        recognizer.delegate = context.coordinator
    }

    func handleUIGestureRecognizerAction(_ recognizer: ExclusiveReactionRecognizer, context: Context) {
        if recognizer.state == .began {
            context.coordinator.onBegan()
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var onBegan: () -> Void
        init(onBegan: @escaping () -> Void) { self.onBegan = onBegan }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            ExclusiveReactionRecognizer.isPostPreviewGesture(other)
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            !ExclusiveReactionRecognizer.isPostPreviewGesture(other)
        }
    }
}

final class ExclusiveReactionRecognizer: UILongPressGestureRecognizer {
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        claimAgainstPreviewMenus()
        super.touchesBegan(touches, with: event)
    }

    private func claimAgainstPreviewMenus() {
        var node: UIView? = view
        while let current = node {
            for other in current.gestureRecognizers ?? [] where other !== self {
                if Self.isPostPreviewGesture(other) {
                    other.require(toFail: self)
                }
            }
            node = current.superview
        }
    }

    static func isPostPreviewGesture(_ gesture: UIGestureRecognizer) -> Bool {
        let name = String(describing: type(of: gesture))
        return name.contains("ContextMenu")
            || name.contains("PreviewInteraction")
            || name.contains("UIContextMenu")
    }
}


/// First http(s) link in a post's text (NSDataDetector, cached per text).
@MainActor
enum PostFirstLink {
    private static var cache: [String: URL?] = [:]
    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    static func find(in text: String?) -> URL? {
        guard var text, !text.isEmpty, text.count < 5000 else { return nil }
        // Find 253a B1: the context menu must not offer or open a link
        // that sits inside a spoiler or details body.
        text = ModulaRichText.redactingHiddenContent(in: text)
        if let hit = cache[text] { return hit }
        let range = NSRange(text.startIndex..., in: text)
        let url = detector?.matches(in: text, range: range)
            .compactMap(\.url)
            .first { ["http", "https"].contains($0.scheme?.lowercased() ?? "") }
        if cache.count > 300 { cache.removeAll() }
        cache[text] = url
        return url
    }
}


/// Up to two #tags from a post that you could mute from its long-press menu (t235u).
enum PostMuteCandidates {
    static func tags(in text: String?, muted: [String]) -> [String] {
        guard var text, text.contains("#") else { return [] }
        // Find 253a B1: "Mute #tag" would read a hidden tag aloud.
        text = ModulaRichText.redactingHiddenContent(in: text)
        let mutedSet = Set(muted.map { $0.lowercased() })
        var seen = Set<String>()
        var out: [String] = []
        guard let regex = try? Regex("#[\\p{L}\\p{N}_]{2,40}") else { return [] }
        for match in text.matches(of: regex) {
            let tag = String(text[match.range])
            let key = tag.lowercased()
            guard !mutedSet.contains(key), !mutedSet.contains(String(key.dropFirst())), seen.insert(key).inserted else { continue }
            out.append(tag)
            if out.count == 2 { break }
        }
        return out
    }
}

// MARK: - Find 607: select part of a post

/// Partial copy for a post, behind exactly the gate Copy text takes.
/// The sheet is handed an id and nothing else: it re-reads the server
/// copy, and only an established public post reaches the one
/// selectable region. A followers-only, private, unknown or
/// unreachable post gets the plain reason and no words at all, so
/// this door can never become the way round the audience check.
struct PostTextSelectionSheet: View {
    let postID: String
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var selectedBody: String?
    @State private var refusal: String?

    var body: some View {
        Group {
            if let selectedBody {
                ModulaSelectableTextSheet(text: selectedBody)
            } else {
                NavigationStack {
                    Group {
                        if let refusal {
                            ContentUnavailableView(
                                "Text not available to copy",
                                systemImage: "lock",
                                description: Text(refusal))
                        } else {
                            ProgressView("Checking who can see this post")
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .navigationTitle("Select text")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Done") { dismiss() }
                        }
                    }
                }
            }
        }
        .task(id: postID) {
            let (server, access) = await PostSharing.checked(postID: postID, app: app)
            guard !Task.isCancelled else { return }
            if access.allowsLink, let text = ModulaSelectableBody.post(server?.text) {
                selectedBody = text
            } else {
                refusal = Self.refusal(access: access, visibility: server?.visibility)
            }
        }
        .accessibilityIdentifier("post.text.selection")
    }

    /// Plain words for this door. The shared gate's own reasons talk
    /// about links and QR codes, which is not what was asked for here.
    static func refusal(access: ShareAccess, visibility: PostVisibility?) -> String {
        if access.allowsLink { return "This post has no text to select." }
        switch visibility {
        case .followers:
            return "This post is for followers only, so its text cannot be copied out of modula."
        case .private:
            return "This post is private, so its text cannot be copied out of modula."
        case .public, .unknown, nil:
            return "modula could not check who can see this post, so no text was made selectable."
        }
    }
}
