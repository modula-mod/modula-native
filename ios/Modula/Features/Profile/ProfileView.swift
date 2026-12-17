import SwiftUI
import UIKit

struct ProfileView: View {
    let userID: String?
    let section: ProfileSection
    @Environment(AppEnvironment.self) private var app
    @Environment(\.openURL) private var openURL
    @Environment(\.trailingInteractionInset) private var trailingInteractionInset
    @Environment(\.leadingInteractionInset) private var leadingInteractionInset
    @Environment(\.shellChromeMetrics) private var shellChromeMetrics
    @Environment(\.spatialSheetContext) private var spatialSheet
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(\.dynamicTypeSize) private var profileTypeSize
    @State private var headerProgress: CGFloat = 0
    /// Story highlights (`highlights` capability): open one, or the editor (nil id = new).
    @State private var openHighlight: StoryHighlightRef?
    @State private var editingHighlight: StoryHighlightRef?
    /// Raw content offset: drives the top-bar title so it only appears once the big name is under it.
    @State private var scrollOffset: CGFloat = 0
    /// Round 15: the own-profile checklist card, hidden for good once dismissed.
    @AppStorage("profile.strength.dismissed.v1") private var strengthDismissed = false
    @State private var mutualsMemo = ProfileMutualsMemo()
    /// This identity's saved widget order, read once per revision.
    @State private var widgetMemo = IdentityWidgetLayoutMemo()
    @AppStorage(IdentityWidgetLayoutStore.revisionKey) private var widgetRevision = 0
    @AppStorage(IdentityTabSubmenuStore.revisionKey) private var submenuRevision = 0
    @AppStorage(IdentitySurfaceStore.revisionKey) private var surfaceRevision = 0
    @State private var surfaceMemo = IdentitySurfaceMemo()
    @Environment(\.accessibilityReduceTransparency) private var navReduceTransparency
    @Environment(\.accessibilityReduceMotion) private var navReduceMotion
    @AppStorage(MascotProfileSettings.showOnProfileKey) private var showProfileMascot = true
    @State private var showsIdentityMenu = false
    @State private var identityMenuInitialMode: IdentityMenuMode = .menu
    @State private var mediaViewer: IdentityPictureViewerContext?
    /// Picture/cover history (server #558), loaded only when the
    /// capability and the list both really succeeded. While that
    /// work is held this never loads and nothing gated renders.
    @State private var identityMediaStore = IdentityMediaStore()
    /// A viewer door that opens after the cover has gone: the media
    /// workspace, or the standing Report identity dialog.
    @State private var pendingMediaAction: ProfileMediaWorkspaceAction?
    @State private var pendingReportIdentity = false
    @State private var mediaAction: ProfileMediaWorkspaceAction?
    @State private var showsShareSheet = false
    @State private var showsModulaCode = false
    @State private var showsIdentityAbout = false
    @State private var showsProfiles = false
    @State private var showsIdentities = false
    /// The owned identity whose real management detail is up, if any.
    @State private var managedIdentity: OwnedIdentity?
    /// The page being created or edited from its own surface, and the
    /// Admin team/people sheet. Editors are offered neither.
    @State private var pageEditor: PageEditorTarget?
    @State private var pageManage: PageEditorTarget?
    /// Whether the person has chosen a shelf themselves: a brand page
    /// may open on its media only until they do.
    @State private var shelfChosenByUser = false
    /// Bumped when a count (or a see-all) chooses a shelf, so the one
    /// identity screen scrolls that shelf into view instead of changing
    /// content silently far below the header.
    @State private var shelfScrollRequest = 0
    /// A count tap travels; a routed opening is already there.
    @State private var shelfScrollAnimated = true
    /// The owner's own hidden built-in, opened by its count or a
    /// route without joining the bar they chose. Nil for everyone
    /// else, and cleared the moment a bar shelf is chosen.
    @State private var transientShelf: ProfileShelfTab?
    /// The route key whose initial landing already happened, so a
    /// re-run of the bootstrap never yanks the person back.
    @State private var landedRouteKey: String?
    /// The scroll view's real container and content insets, so the
    /// shelf landing is measured against the rect `scrollTo`
    /// actually aligns in, not the window.
    @State private var shelfViewport = ProfileShelfViewport()
    /// The text row's measured height: 48 points, taller at
    /// accessibility text sizes.
    @State private var shelfBarHeight: CGFloat = 48
    @State private var showsTabEditor = false
    /// Custom profile tab selected in the shelf (DESIGN §10.4); nil means a
    /// built-in shelf is showing.
    @State private var selectedCustomTab: ProfileTabDto?
    @State private var monetisationStatus: MonetisationStatus?
    @State private var myMonetisationSubscription: CreatorSubscription?
    @State private var monetisationSheet: ProfileMonetisationSheet?
    @State private var followBusy = false
    /// People-list rows with a follow/unfollow request in flight.
    @State private var followBusyIDs: Set<String> = []
    @State private var copiedBanner = false
    /// Dominant colour of the real avatar image; tints the aurora hero and glow ring.
    @State private var avatarTint: Color?
    @State private var contentTab: ProfileContentTab = .posts
    @State private var shelf: ProfileShelfTab = .posts
    /// This viewer's remembered shelf views for this identity
    /// (find 399), loaded once the real handle is known.
    @State private var shelfChoice = IdentityShelfChoice()
    @State private var shelfChoiceHandle: String?
    @State private var showsFrames = false
    @State private var showsRecap = false
    @Namespace private var shelfNamespace
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.colorScheme) private var colorScheme
    /// This viewer's posts layout for this identity's Posts tab,
    /// loaded with the shelf choice once the real handle is known.
    @State private var postLayoutChoice: ProfilePostLayout = .grid
    /// The standing device-wide media tile size the grids read.
    @AppStorage(ModulaGridSize.storageKey) private var gridSizeRaw = ModulaGridSize.standard.rawValue
    #if DEBUG
    /// DEBUG-only: `--debug-autoscroll` scrolls the page for screen recordings.
    @State private var debugScrollPosition = ScrollPosition(edge: .top)
    #endif

    private var identity: ProfileIdentity {
        .resolving(routeUserID: userID)
    }

    /// The identity panel's root and nowhere else: there the page is
    /// clear over the shared frost and its sticky header frosts in that
    /// material. Pushed, in its tab, or inside another panel it is the
    /// canvas page it always was.
    private var isIdentityPanelRoot: Bool { spatialSheet?.isIdentityPanelRoot == true }

    private var accountHandle: String? {
        app.auth.account?.primaryHandle
    }

    private var session: ProfileSessionState {
        app.profile.session(for: identity, handleHint: accountHandle)
    }

    private var profile: ModulaProfile? {
        let raw = session.profile
        if app.profile.visitorPreviewActive, isOwnProfile {
            return raw?.visitorVisible
        }
        return raw
    }

    /// The PRIMARY identity only, despite the old name: Saved, Drafts,
    /// the creator dashboard, Edit Identity and every other account-
    /// private surface key off this, and none of them may appear on an
    /// acting or owned identity. Standing in general is
    /// `relationship`, below.
    private var isOwnProfile: Bool {
        if identity == .me { return true }
        guard let profile else { return false }
        // Same account id also counts (profile opened by id after a handle change).
        if let accountID = app.auth.account?.accountId, profile.id == accountID { return true }
        guard let accountHandle, !accountHandle.isEmpty else { return false }
        return profile.handle.caseInsensitiveCompare(accountHandle) == .orderedSame
    }

    /// Who the signed-in person is to the identity on screen. Resolved
    /// from the route handle even before the profile lands, so the
    /// acting identity is never a stranger for a frame.
    private var relationship: ProfileViewerRelationship {
        ProfileViewerRelationship.resolve(
            isPrimary: isOwnProfile,
            actorID: profile?.actorID,
            handle: profile?.handle ?? userID ?? "",
            actingActorID: app.actingActor.actingActorId,
            actingHandle: app.actingActor.actingHandle ?? app.actingActor.actingProfile?.handle,
            owned: app.identities.secondaryIdentities.map { (actorID: $0.actorId, handle: $0.handle) },
            pages: app.actingActor.pages.map { (actorID: $0.actorId, handle: $0.handle) })
    }

    private func relationship(to person: ModulaProfile) -> ProfileViewerRelationship {
        let isPrimary = (app.auth.account?.accountId).map { person.id == $0 } ?? false
            || (accountHandle.map { !$0.isEmpty && person.handle.caseInsensitiveCompare($0) == .orderedSame } ?? false)
        return ProfileViewerRelationship.resolve(
            isPrimary: isPrimary,
            actorID: person.actorID,
            handle: person.handle,
            actingActorID: app.actingActor.actingActorId,
            actingHandle: app.actingActor.actingHandle ?? app.actingActor.actingProfile?.handle,
            owned: app.identities.secondaryIdentities.map { (actorID: $0.actorId, handle: $0.handle) },
            pages: app.actingActor.pages.map { (actorID: $0.actorId, handle: $0.handle) })
    }

    /// The owned-identity record for this page, when the account owns
    /// it: the one real management path (page fields, team, people,
    /// ownership) a secondary identity has.
    private var ownedIdentityRecord: OwnedIdentity? {
        app.identities.secondaryIdentities.first { record in
            if let actorID = profile?.actorID, !actorID.isEmpty { return record.actorId == actorID }
            let handle = profile?.handle ?? userID ?? ""
            return !handle.isEmpty && record.handle.caseInsensitiveCompare(handle) == .orderedSame
        }
    }

    /// The actor id to act as, from the profile DTO or the lists that
    /// proved the standing -- never invented.
    private var managedActorID: String? {
        if let actorID = profile?.actorID, !actorID.isEmpty { return actorID }
        if let record = ownedIdentityRecord { return record.actorId }
        let handle = profile?.handle ?? userID ?? ""
        return app.actingActor.pages.first {
            !handle.isEmpty && $0.handle.caseInsensitiveCompare(handle) == .orderedSame
        }?.actorId
    }

    /// Which architecture this identity is (Andrei, 2026-12-14 10:03):
    /// personal, organisation, team, a page with its category, or a
    /// plain unknown. The primary is personal by proven fact; everyone
    /// else is read as the DTO sent them.
    /// The surface this identity is shown with. Only the owner's own
    /// device holds a choice, so visitor preview and everyone else
    /// get the expressive default, opaque -- the same honesty as the
    /// widget order. Company, Page and Team surfaces never read it.
    private func surfaceChoice(_ profile: ModulaProfile) -> IdentitySurfaceChoice {
        guard isOwnProfile, !app.profile.visitorPreviewActive else {
            return IdentitySurfaceChoice()
        }
        return surfaceMemo.choice(account: accountHandle, handle: profile.handle,
                                  revision: surfaceRevision)
    }

    private func isExpressive(_ profile: ModulaProfile) -> Bool {
        surfaceChoice(profile).resolvedLayout == .expressive
    }

    private func isTransparent(_ profile: ModulaProfile) -> Bool {
        IdentityTransparentPolicy.isActive(
            requested: surfaceChoice(profile).wantsTransparent,
            systemReduceTransparency: navReduceTransparency,
            inAppReduceTransparency: app.appearance.contrastTransparency == .reduceTransparency)
    }

    private func presentation(_ profile: ModulaProfile) -> IdentityPresentation {
        profile.presentation(isPrimary: relationship == .primary)
    }

    /// #744's relationship refined with the page lists: owner, Admin,
    /// Editor, or a role no list has named yet. Never re-derived from
    /// handles here.
    private var standing: IdentityStanding {
        .resolve(
            relationship: relationship,
            hasOwnedRecord: ownedIdentityRecord != nil,
            pageAccess: managedActorID.flatMap { app.actingActor.pageAccess(actorId: $0)?.access })
    }

    private func pageTarget(_ profile: ModulaProfile) -> PageEditorTarget? {
        guard let actorID = managedActorID else { return nil }
        return PageEditorTarget(
            actorId: actorID, handle: profile.handle,
            displayName: profile.displayName, kind: profile.kind,
            access: standing == .owner ? "owner" : "admin")
    }

    var body: some View {
        Group {
            if section == .edit {
                editDestination
            } else {
                profileChrome
            }
        }
        .task(id: taskKey) {
            await bootstrap()
            await app.stories.loadIfNeeded()
            // A route opened as followers, following, modules,
            // connections, links or posts lands ON that shelf, once
            // the profile, the catalogue, the standing lists, the
            // routed list and the highlights above the shelf are in
            // -- it used to select the shelf and open at the cover.
            if let profile, presentation(profile).isPersonal {
                await loadMutuals(profile)
            }
            landOnRoutedShelfIfNeeded()
        }
        .task(id: "\(accountHandle ?? "")|\(profile?.handle ?? "")") {
            guard let profile else { return }
            let handle = profile.handle
            let key = "\(accountHandle ?? "")|\(handle)"
            guard shelfChoiceHandle != key else { return }
            shelfChoiceHandle = key
            var choice = IdentityShelfChoiceStore.load(account: accountHandle, handle: handle)
            choice.apply(section: section)
            // Against the routed or initial shelf this opening
            // actually lands on, never a fixed Posts-then-Media
            // order the tab out of sight could win.
            shelfChoice = reconciled(choice, handle: handle,
                                     active: selectedShelf(profile))
            postLayoutChoice = IdentityTabLayoutStore.load(
                account: accountHandle, handle: handle, tab: .posts)
        }
        .task(id: profile?.avatarURL) {
            if isOwnProfile, let profile {
                // Lets every ModulaAvatar of "me" carry the open-to arc frame.
                ProfileAvatarOverlayStore.shared.bind(accountID: app.auth.account?.accountId)
                ProfileAvatarOverlayStore.shared.noteOwnAvatar(profile.avatarURL)
            }
            guard let url = profile?.avatarURL else {
                avatarTint = nil
                return
            }
            avatarTint = await ModulaImageTint.tint(for: url, cacheKey: "tint:\(url.path)", client: app.client)
        }
        .task(id: "\(profile?.id ?? "")|\(profile?.avatarURL?.absoluteString ?? "")|\(profile?.coverURL?.absoluteString ?? "")") {
            // The gated history, re-read when the current picture or
            // cover really changes. On a server without it this is
            // one cached /v1/meta answer and nothing renders.
            guard let profile else { return }
            await identityMediaStore.load(
                profileID: profile.id, client: app.client, force: true)
        }
        .task(id: "mute|\(app.auth.account?.accountId ?? "")|\(profile?.id ?? "")") {
            guard app.auth.isSignedIn, profile != nil, relationship.showsStrangerActions else { return }
            await app.profile.loadMuteStateIfNeeded()
        }
        .onChange(of: submenuRevision) { _, _ in
            // A submenu edit applies at once: a view or sort just
            // hidden never stays on show under a menu that no
            // longer names it.
            guard let profile else { return }
            let handle = profile.handle
            let next = reconciled(shelfChoice, handle: handle,
                                  active: selectedShelf(profile))
            if next != shelfChoice {
                shelfChoice = next
                IdentityShelfChoiceStore.save(next, account: accountHandle, handle: handle)
            }
        }
        .onChange(of: profile.map { selectedShelf($0) }) { _, active in
            // The shelf on show can move without a tap -- a routed
            // transient landing, or a brand page opening on its
            // media once real media arrives -- so the shared sort
            // follows it there too, once this identity's stored
            // choice is the one in hand. A tap already applied
            // that tab's default, so this never overrules a choice.
            guard let profile, let active,
                  shelfChoiceHandle == "\(accountHandle ?? "")|\(profile.handle)"
            else { return }
            let next = reconciled(shelfChoice, handle: profile.handle, active: active)
            if next != shelfChoice { shelfChoice = next }
        }
        .onChange(of: app.auth.account?.accountId) { _, _ in
            Task { await bootstrap() }
        }
        .onChange(of: profile?.id) { _, _ in
            shelfChosenByUser = false
            shelf = .posts
            transientShelf = nil
            selectedCustomTab = nil
        }
        .overlay(alignment: .bottom) {
            if let message = app.profile.actionError {
                ModulaErrorBanner(message: message, identifier: "profile.banner") {
                    app.profile.clearActionError()
                }
            }
        }
        .profileMediaWorkspace(profile: profile, action: $mediaAction) { kind in
            guard let profile else { return }
            switch kind {
            case .avatar: openAvatarViewer(profile)
            case .cover: openCoverViewer(profile)
            }
        }
        .fullScreenCover(item: $mediaViewer, onDismiss: {
            if let pending = pendingMediaAction {
                pendingMediaAction = nil
                mediaAction = pending
            } else if pendingReportIdentity {
                pendingReportIdentity = false
                openIdentityMenu(.report)
            }
        }) { context in
            IdentityPictureViewer(
                profile: context.profile, kind: context.kind,
                standing: context.standing, store: identityMediaStore,
                onOwnerAction: { action in
                    pendingMediaAction = action
                    mediaViewer = nil
                },
                onReportIdentity: {
                    pendingReportIdentity = true
                    mediaViewer = nil
                }
            ) {
                mediaViewer = nil
            }
        }
        .sheet(isPresented: $showsShareSheet) {
            Group {
                // Shared-sheet step 3 (F1): ModulaShareSheet no longer sets its
                // own detents, so this non-central host owns the sizing —
                // Measured content, like the central path.
                ModulaSheet(sizing: .content()) {
                    if let profile {
                        ProfileShareSheet(profile: profile)
                    }
                }
            }
            .modulaSheetStyle()
        }
        .sheet(item: $monetisationSheet) { sheet in
            Group {
                switch sheet {
                case .subscribe(let tiers, let viewerSubscription, let currency):
                    if let profile {
                        ModulaSheet(sizing: .form) {
                            SubscribeSheet(handle: profile.handle, displayName: profile.displayName, tiers: tiers, viewerSubscription: viewerSubscription, currency: currency) {
                                monetisationSheet = nil
                                Task { await loadMonetisationState(for: profile) }
                            }
                        }
                    }
                case .tip(let currency):
                    if let profile {
                        ModulaSheet(sizing: .form) {
                            TipSheet(handle: profile.handle, displayName: profile.displayName, currency: currency) {
                                monetisationSheet = nil
                            }
                        }
                    }
                }
            }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $showsModulaCode) {
            Group {
                // Shared-sheet step 5.
                ModulaSheet(sizing: .form) {
                    if let profile {
                        ModulaProfileCodeView(profile: profile) {
                            showsModulaCode = false
                        }
                }
            }
            .modulaSheetStyle()
            }
        }
        .sheet(isPresented: $showsIdentityAbout, onDismiss: {
            if pendingReportIdentity {
                pendingReportIdentity = false
                openIdentityMenu(.report)
            }
        }) {
            if let profile {
                IdentityAboutView(
                    handle: profile.handle, profile: profile,
                    isPrimary: relationship == .primary,
                    canReport: relationship.showsStrangerActions,
                    onReport: { pendingReportIdentity = true })
            }
        }
        .sheet(isPresented: $showsProfiles) {
            Group {
                ModulaSheet(sizing: .full) {
                    NavigationStack {
                        ProfileProfilesView()
                    }
                }
            }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $showsIdentities) {
            Group {
                ModulaSheet(sizing: .full) {
                    NavigationStack {
                        IdentitiesView()
                    }
                }
            }
            .modulaSheetStyle()
        }
        .sheet(item: $managedIdentity) { record in
            Group {
                ModulaSheet(sizing: .full) {
                    NavigationStack {
                        IdentityDetailView(identity: record)
                    }
                }
            }
            .modulaSheetStyle()
        }
        .sheet(item: $pageEditor, onDismiss: { Task { await refreshCurrent() } }) { target in
            Group {
                ModulaSheet(sizing: .full) {
                    NavigationStack {
                        PageManagementView(target: target)
                    }
                }
            }
            .modulaSheetStyle()
        }
        .sheet(item: $pageManage) { target in
            Group {
                ModulaSheet(sizing: .full) {
                    NavigationStack {
                        PageManageSheet(target: target)
                    }
                }
            }
            .modulaSheetStyle()
        }
        // The editor writes the server tab set; closing it re-reads
        // the real identity, so a created, renamed, hidden or
        // reordered tab stands in the row at once instead of the
        // stale DTO this screen opened with.
        .sheet(isPresented: $showsTabEditor, onDismiss: { Task { await refreshCurrent() } }) {
            // Large, always: with no detent the editor opened
            // part-height and its last rows stood cut at the
            // bottom of the screen (2026-12-15 video). The people
            // shelves on show go in too, so the editor accounts
            // for every word in the row.
            ProfileTabsEditorView(peopleTitles: shelfTabs
                .filter { [.followers, .following, .connections, .links].contains($0) }
                .map(\.title), account: accountHandle, handle: profile?.handle)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
        }
        .sheet(isPresented: $showsFrames) {
            Group {
                // Shared-sheet step 5.
                ModulaSheet(sizing: .full) {
                    ProfileAvatarOverlayEditor()
                }
            }
            .modulaSheetStyle()
        }
        .fullScreenCover(isPresented: $showsRecap) {
            RecapViewerView()
        }
        .task {
            // P20: probe once per session so the entry can appear outside
            // December when a recap already exists.
            await app.recap.checkAvailabilityIfNeeded()
        }
        .overlay(alignment: .top) {
            if copiedBanner {
                Text("Link copied")
                    .font(.footnote.weight(.semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .modulaGlass(in: Capsule(), interactive: false)
                    .padding(.top, 56)
                    .transition(.opacity)
            }
        }
        .overlay(alignment: .bottom) {
            if let profile, relationship.showsStrangerActions,
               app.profile.muteState(profileID: profile.id).isMuted, !showsIdentityMenu {
                HStack(spacing: 10) {
                    Image(systemName: "speaker.slash.fill")
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Muted").font(.subheadline.weight(.semibold))
                        Text("Their posts stay out of your feeds.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Button("Unmute") { toggleMute(profile) }
                        .font(.subheadline.weight(.semibold))
                        .disabled(app.profile.isMuteBusy(profileID: profile.id))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .modulaChromePanel(in: Capsule())
                .padding(.horizontal, 16)
                .padding(.bottom, isIdentityPanelRoot ? 12
                         : shellChromeMetrics.reservedBottomHeight + shellChromeMetrics.opticalClearance)
                .transition(.opacity)
                .accessibilityIdentifier("profile.mutedState")
            }
        }
        .overlay {
            // The menu is sized from the room this screen actually
            // leaves, anchored under the trailing ellipsis it grows
            // from -- never a fixed card that clips on a small phone
            // or floats half a screen tall on a large one.
            if showsIdentityMenu, let profile {
            GeometryReader { geo in
                ZStack(alignment: .topTrailing) {
                    Color.black.opacity(0.16)
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                        .onTapGesture { closeIdentityMenu() }
                        .accessibilityLabel("Close identity options")
                        .accessibilityAddTraits(.isButton)
                    IdentityMenuPanel(
                        profile: profile,
                        presentation: presentation(profile),
                        standingLine: identityStandingLine(profile),
                        layout: identityMenuLayout(profile),
                        availableSize: geo.size,
                        initialMode: identityMenuInitialMode,
                        subtitle: { identityMenuSubtitle($0, profile: profile) },
                        onAction: { handleIdentityMenuAction($0, profile: profile) },
                        onBlock: {
                            let done = await app.profile.block(
                                identity: identity, handleHint: profile.handle)
                            if done {
                                app.navigation.flash("Blocked @\(profile.handle)", symbol: "hand.raised.fill")
                            }
                            return done
                        },
                        onReport: { category, details in
                            let done = await app.profile.report(
                                identity: identity, handleHint: profile.handle,
                                category: category, details: details)
                            if done {
                                app.navigation.flash("Report sent. Thank you.", symbol: "checkmark.shield")
                            }
                            return done
                        },
                        onClose: { closeIdentityMenu() })
                    .padding(.top, 6)
                    .padding(.horizontal, 12)
                    .transition(systemReduceMotion
                        ? .opacity
                        : .scale(scale: 0.9, anchor: .topTrailing).combined(with: .opacity))
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topTrailing)
            }
            }
        }
        .animation(systemReduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.84),
                   value: showsIdentityMenu)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("profile.\(section.rawValue)")
    }

    // MARK: - Edit

    @ViewBuilder
    private var editDestination: some View {
        if isOwnProfile || identity == .me {
            ProfileEditView()
                .task {
                    if let profile {
                        app.profile.beginEditing(from: profile)
                    } else {
                        await bootstrap()
                        if let profile = app.profile.session(for: identity, handleHint: accountHandle).profile {
                            app.profile.beginEditing(from: profile)
                        }
                    }
                }
        } else {
            ModulaEmptyState(
                title: "Can’t edit this identity",
                message: "You can only edit your own identity.",
                symbol: "pencil.slash"
            )
            .modulaCanvas()
        }
    }

    // MARK: - Main chrome

    private var profileChrome: some View {
        ZStack(alignment: .top) {
            if let profile, presentation(profile).isPersonal, isTransparent(profile) {
                IdentityTransparentBackground(profile: profile, tint: heroTint)
            }
            ScrollViewReader { identityScroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    // Zero-height anchor for tab-reselect scroll-to-top only. The
                    // GeometryReader preference reader that used to sit here
                    // published the offset on every scroll frame and wrote
                    // headerProgress a second time, duplicating (and defeating
                    // the saturation gate of) the onScrollGeometryChange below.
                    Color.clear
                        .frame(height: 0)
                        .modulaScrollsToTopOnReselect(.profile)
                    // Crash fix (30 Nov logs): type-erased so the chrome's concrete view type stays shallow.
                    AnyView(content)
                        // One bottom inset, from the metrics: in a tab
                        // RootView already reserves the whole floating
                        // chrome as scroll margin, so this is only the
                        // optical clearance its contract asks screens
                        // for; in the panel, which covers the chrome, it
                        // is that same clearance above the home
                        // indicator. The old +64 here plus a 96 pt bottom
                        // content margin counted the bar twice more and,
                        // by setting its own margin, also replaced
                        // RootView's real one.
                        .padding(.bottom, shellChromeMetrics.contentBottomInset)
                }
            }
            .modulaSoftScrollEdge()
            .modulaFreezesScrollDuringReactions()
            // Round 13: Back to top once you're a couple of screens into the posts.
            .modulaBackToTop(.profile, identifier: "profile.backToTop",
                             bottomPadding: isIdentityPanelRoot ? 12 : shellChromeMetrics.reservedBottomHeight + shellChromeMetrics.opticalClearance)
            .modifier(ProfileTopEdgeEffectHidden())
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top
            } action: { _, newOffset in
                // Speed: both values saturate (header at 96 pt, nav title past the name band), so
                // stop writing state once saturated — scrolling the post grid used to re-run this
                // whole body every frame.
                let progress = ModulaScrollProgress.progress(offsetY: max(0, newOffset), collapseDistance: 96)
                if abs(progress - headerProgress) >= 0.01 || (progress != headerProgress && (progress == 0 || progress == 1)) {
                    headerProgress = progress
                }
                let clamped = min(max(0, newOffset.rounded()), navBarBandEnd + 1)
                if abs(clamped - scrollOffset) >= 1 { scrollOffset = clamped }
            }
            .onScrollGeometryChange(for: ProfileShelfViewport.self) { geometry in
                ProfileShelfViewport(containerHeight: geometry.containerSize.height,
                                     contentInsetTop: geometry.contentInsets.top,
                                     contentInsetBottom: geometry.contentInsets.bottom)
            } action: { _, viewport in
                if viewport != shelfViewport { shelfViewport = viewport }
            }
            // Save the scroll position once scrolling settles rather than on
            // every frame: each write mutated the shared ProfileStore and
            // invalidated every view observing it.
            .onScrollPhaseChange { _, newPhase, context in
                guard newPhase == .idle, let handle = profile?.handle else { return }
                app.profile.rememberScroll(
                    identity: identity,
                    handleHint: handle,
                    section: section,
                    offset: context.geometry.contentOffset.y + context.geometry.contentInsets.top
                )
            }
            // No top content margin, no negative padding cancelling one,
            // and no system refresh control (Andrei, 2026-12-13 22:24:
            // the cover stretches up and morphs). A system control lives
            // in the band a pull reveals, so keeping it meant the cover
            // could not stretch to the top edge -- filmed, a dark empty
            // band over a cover sliding down, and before that the cover
            // painting over the spinner and a grey flash at the trigger
            // when the control changed the inset. The page's own pull
            // (`profileCoverRefresh`, Home's pattern) reads the same
            // geometry, changes no inset ever, and puts its indicator
            // over the stretched cover: no band, no duplicate spinner,
            // no jump at the threshold, and release is the scroll
            // view's own bounce. The bottom margin is RootView's in a
            // tab and nobody's in the panel; this page sets neither.
            .profileCoverRefresh {
                // Own task so the pull tearing down can't cancel the request.
                await Task { await refreshCurrent() }.value
                HapticEngine.shared.play(.lightImpact)
                ModulaMascotEvent.post(.refresh)
            }
            #if DEBUG
            .scrollPosition($debugScrollPosition)
            .task(id: profile != nil) {
                // `--debug-scroll-y <y>`: park the page at a fixed offset (simulator screenshots).
                let args = ProcessInfo.processInfo.arguments
                if profile != nil, let i = args.firstIndex(of: "--debug-scroll-y"), i + 1 < args.count, let y = Double(args[i + 1]) {
                    try? await Task.sleep(for: .seconds(1.2))
                    debugScrollPosition.scrollTo(y: y)
                    return
                }
                guard profile != nil, ProcessInfo.processInfo.arguments.contains("--debug-autoscroll") else { return }
                try? await Task.sleep(for: .seconds(1.5))
                for (y, duration) in [(260.0, 1.4), (620.0, 1.8), (1_000.0, 1.8), (0.0, 2.2)] {
                    withAnimation(.easeInOut(duration: duration)) { debugScrollPosition.scrollTo(y: y) }
                    try? await Task.sleep(for: .seconds(duration + 0.8))
                }
            }
            #endif
            .onChange(of: shelfScrollRequest) { _, request in
                // The shelf anchor sits just above the tab bar, and it
                // lands at the pin line -- safe area plus the 44 pt
                // navigation bar -- never at the scroll view's top,
                // where the floating shelf and the header blur covered
                // the first row (and, on a kind surface with no pinned
                // copy, the bar itself). One frame first, so the shelf
                // that just swapped height has laid out; the token
                // coalesces a fast second tap to its own request.
                let animated = shelfScrollAnimated
                let landing = ProfileShelfLanding(
                    safeAreaTop: ProfileFullBleedMetrics.windowSafeAreaTop,
                    shelfBarHeight: shelfBarHeight)
                let viewport = shelfViewport
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(16))
                    guard shelfScrollRequest == request else { return }
                    let animation: Animation? = animated && !ModulaEffectGate.reduceMotion(systemReduceMotion)
                        ? .snappy(duration: 0.35) : nil
                    withAnimation(animation) {
                        identityScroll.scrollTo(ProfileIdentityFlow.shelfAnchorID,
                                                anchor: landing.unitPoint(viewport: viewport))
                    }
                }
            }
            }

            // One progressive top blur for the whole page: held at full
            // strength through everything the header occupies, then
            // fading to clear below it. When the tabs pin it simply grows
            // to sit under them; the tabs are drawn above it, crisp on
            // their own glass.
            headerBlur
            if shelfPinned, let profile {
                shelfBar(profile, floating: true)
                    .padding(.top, ProfileFullBleedMetrics.windowSafeAreaTop + 44)
                    .frame(maxWidth: .infinity, alignment: .top)
                    .zIndex(2)
                    .transition(.opacity)
            }
        }
        // Motion step 5: one timing for the shelf crossfade and the blur growth (0.2 s),
        // so the pin swap reads as a single settle. The floating copy is NOT driven off
        // headerProgress: it saturates at offset 96, long before the shelf (a pinned
        // section header after hero + details) reaches the pin line — a headerProgress
        // fade would show two tab rows at once. The swap stays at the pin line, where
        // the two copies coincide exactly (both tops at windowSafeAreaTop + 44).
        .animation(ModulaEffectGate.reduceMotion(systemReduceMotion) ? nil : .easeOut(duration: 0.2), value: shelfPinned)
        .ignoresSafeArea(edges: .top)
        .modifier(ProfileRootBackgroundModifier(clear: isIdentityPanelRoot))
        .environment(\.profileAccentColor, IdentityLook.color(hex: profile?.coverColour, scheme: colorScheme) ?? profile?.presentation.accent.flatMap { IdentityLook.color(hex: $0.hex, scheme: colorScheme) })
        .modulaImmersiveSystemNavigation()
        .modulaSpatialSheetClose()
        .toolbar {
            ToolbarItem(placement: .principal) {
                let t = navBarProgress
                HStack(spacing: 8) {
                    if let profile {
                        // Same picture source as the hero avatar (photo, same image cache key, or the
                        // mascot when that's what the hero shows) so the bar never falls back to initials
                        // while the big avatar shows a picture. Grows 18 → 28 pt as it lands.
                        Group {
                            if presentation(profile).isPersonal {
                                ProfileAvatarContent(profile: profile, size: 28)
                            } else {
                                IdentityMarkView(shape: presentation(profile).markShape,
                                                 name: profile.displayName, handle: profile.handle,
                                                 imageURL: profile.avatarURL, size: 28)
                            }
                        }
                        .scaleEffect(navReduceMotion ? 1 : 0.64 + 0.36 * t)
                    }
                    Text(compactTitle)
                        .font(.headline.weight(.semibold))
                        .lineLimit(1)
                }
                .opacity(t)
                .offset(y: navReduceMotion ? 0 : (1 - t) * 8)
                .allowsHitTesting(t > 0.5)
                .accessibilityHidden(t < 0.5)
                .accessibilityLabel(compactTitle)
            }
            // Own profile: QR and Edit share one capsule with "…" (was three
            // separate glass circles with fixed spacers between them).
            if let profile {
                ToolbarItem(placement: .topBarTrailing) {
                    ModulaHeaderActionGroup {
                        if relationship.isManaged {
                            Button {
                                showsModulaCode = true
                                HapticEngine.shared.play(.selection)
                            } label: {
                                Image(systemName: "qrcode")
                            }
                            .accessibilityLabel(isOwnProfile ? "My Modula Code" : "Modula Code")
                            .accessibilityIdentifier("profile.qr.toolbar")
                        }
                        if isOwnProfile {
                            // Edit is the primary's editor only; a managed
                            // identity is managed from its own menu.
                            Button {
                                openSection(.edit)
                                HapticEngine.shared.play(.navigation)
                            } label: {
                                Image(systemName: "pencil")
                            }
                            .accessibilityLabel("Edit Identity")
                            .accessibilityIdentifier("profile.edit.toolbar")
                        }
                        // The one identity menu: modula's own liquid
                        // panel, growing from this ellipsis -- never the
                        // stock menu and its stock popovers.
                        Button {
                            if showsIdentityMenu {
                                closeIdentityMenu()
                            } else {
                                openIdentityMenu(.menu)
                            }
                        } label: {
                            Image(systemName: "ellipsis")
                        }
                        .accessibilityLabel("Identity options")
                        .accessibilityIdentifier("profile.more")
                    }
                }
            }
        }
    }

    /// The sticky header's backdrop. Two surfaces, one geometry: on the
    /// canvas page the shared edge blur settling into the canvas; at the
    /// identity panel's root the panel's own frost, ramp-masked the way
    /// the Accessories region masks it -- a canvas edge blur there would
    /// settle to a near-opaque canvas slab over the frost, worst on OLED
    /// and the tinted themes. Either way the hold covers the safe area,
    /// the bar and the pinned shelf when it is there, so nothing scrolling
    /// under the sticky name stays legible through it, and the fade is
    /// only the strip below. Reduce Transparency is opaque in both.
    private var headerBlur: some View {
        let header = ProfileFullBleedMetrics.windowSafeAreaTop + 44
        // The measured row, not a nominal height: accessibility
        // text sizes grow it, and the backdrop must hold through
        // all of it.
        let protectedHeight = header + (shelfPinned ? shelfBarHeight : 0)
        // 56 pt of progressive fade under the pinned identity
        // menu (Andrei, 2026-12-15), not 30: the shared
        // theme-matched ModulaEdgeBlur (canvas or panel frost,
        // opaque under Reduce Transparency) holds full strength
        // through the header and tabs, then melts the posts
        // scrolling under it instead of cutting them on a line.
        // It is a backdrop behind the row, never a filter over
        // it, so View and Edit stay outside any filtered layer.
        let totalHeight = header + (shelfPinned ? shelfBarHeight + 56
                                                : ModulaEdgeBlur.restingFade)
        let solid = ProfileScrollMath.headerSolidFraction(protectedHeight: protectedHeight,
                                                          totalHeight: totalHeight)
        let reduceTransparency = navReduceTransparency
            || app.appearance.contrastTransparency == .reduceTransparency
        return Group {
            if isIdentityPanelRoot {
                let stops = ModulaEdgeBlurRamp.held(ModulaEdgeBlurRamp.materialStops(), solid: solid)
                FullBodyPanelBackdrop(reduceTransparency: reduceTransparency)
                    .mask {
                        LinearGradient(
                            stops: stops.map { Gradient.Stop(color: .black.opacity($0.opacity),
                                                             location: $0.location) },
                            startPoint: .top, endPoint: .bottom)
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            } else {
                ModulaEdgeBlur(edge: .top, extendsIntoSafeArea: false, solid: solid,
                               reduceTransparency: reduceTransparency)
            }
        }
        .frame(height: totalHeight)
        // The cover bleeds to the top edge at rest: the blur only fades in once the cover's
        // bottom scrolls up under the header (Andy t195u).
        .opacity(shelfPinned ? 1 : topBlurOpacity)
        .animation(ModulaEffectGate.reduceMotion(systemReduceMotion) ? nil : .easeOut(duration: 0.2), value: shelfPinned)
    }

    /// 0 at rest (cover fully visible) → 1 over a short 24 pt range once the cover's bottom
    /// reaches the bottom of the header bar.
    /// The header band on show: the person's cinematic cover, or the
    /// shorter architectural band a non-person identity carries. The
    /// blur and the compact title follow whichever is really there.
    private var headerBandHeight: CGFloat {
        let safeTop = ProfileFullBleedMetrics.windowSafeAreaTop
        if let profile, !presentation(profile).isPersonal { return safeTop + 104 }
        return ProfileFullBleedMetrics.coverHeight(sizeClass: sizeClass, safeAreaTop: safeTop, accessibility: profileTypeSize.isAccessibilitySize)
    }

    private var topBlurOpacity: CGFloat {
        let safeTop = ProfileFullBleedMetrics.windowSafeAreaTop
        let cover = headerBandHeight
        let start = cover - (safeTop + 44)
        return min(max((scrollOffset - start) / 24, 0), 1)
    }

    /// 1 at rest → 0 as the hero avatar's top half passes under the header bar. Opacity only:
    /// no geometry, so the avatar can't leave its notch.
    private var heroAvatarOpacity: Double {
        let safeTop = ProfileFullBleedMetrics.windowSafeAreaTop
        let cover = ProfileFullBleedMetrics.coverHeight(sizeClass: sizeClass, safeAreaTop: safeTop, accessibility: profileTypeSize.isAccessibilitySize)
        let avatar = ProfileIdentityMetrics.avatarSize(sizeClass: sizeClass)
        let avatarTop = cover - ProfileIdentityMetrics.overlap(avatarSize: avatar)
        let start = avatarTop - (safeTop + 44)
        return Double(min(max(1 - (scrollOffset - start) / (avatar * 0.6), 0), 1))
    }

    /// Offset past which `navBarProgress` is fully 1 (nothing above it changes the header).
    private var navBarBandEnd: CGFloat {
        let safeTop = ProfileFullBleedMetrics.windowSafeAreaTop
        let cover = headerBandHeight + (profile.map { presentation($0).isPersonal } == false ? 64 : 0)
        let avatar = ProfileIdentityMetrics.avatarSize(sizeClass: sizeClass)
        return cover + 24 + 0 * avatar - (safeTop + 44) + 36
    }

    /// 0 → 1 as the name moves into the nav bar (eased so the bar fades in with the title).
    private var navBarProgress: CGFloat {
        // The big name sits just under the avatar, below the cover. Only once it has
        // scrolled up under the header bar does the compact avatar + name fade in.
        // A kind header's name sits below its seal, a little further down its band.
        let safeTop = ProfileFullBleedMetrics.windowSafeAreaTop
        let cover = headerBandHeight + (profile.map { presentation($0).isPersonal } == false ? 64 : 0)
        let avatar = ProfileIdentityMetrics.avatarSize(sizeClass: sizeClass)
        // Name now sits beside the avatar, just under the cover edge.
        let nameY = cover + 24 + 0 * avatar
        let headerBottom = safeTop + 44
        let x = min(max((scrollOffset - (nameY - headerBottom)) / 36, 0), 1)
        return x * x * (3 - 2 * x)
    }

    /// The identity's own look first, in this scheme's exact
    /// contrast-checked variant (find 409); then the avatar colour,
    /// a legacy accent in the same treatment, and the viewer's accent.
    private var heroTint: Color {
        if let look = IdentityLook.color(hex: profile?.coverColour, scheme: colorScheme) { return look }
        if let avatarTint { return avatarTint }
        if let accent = profile?.presentation.accent,
           let colour = IdentityLook.color(hex: accent.hex, scheme: colorScheme) { return colour }
        return app.appearance.liveAccent
    }

    private var postLayout: Binding<ProfilePostLayout> {
        Binding(
            get: { postLayoutChoice },
            set: { layout in
                postLayoutChoice = layout
                if let handle = profile?.handle {
                    IdentityTabLayoutStore.save(
                        layout, account: accountHandle, handle: handle, tab: .posts)
                }
            }
        )
    }

    private var largeTitle: String {
        // Cover + identity carry the name; keep large title empty so it dissolves cleanly.
        ""
    }

    private var compactTitle: String {
        profile?.displayName ?? (isOwnProfile ? "Identity" : "Identity")
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        switch session.loadState {
        case .loading where profile == nil:
            ProfileSkeleton()
                .padding(.top, 0)
        case .failed(let message) where profile == nil:
            ModulaErrorState(message: message) {
                Task { await refreshCurrent() }
            }
            .padding(.top, 120)
            .padding(.horizontal, ModulaLayout.contentInset)
        case .notFound where profile == nil:
            ModulaEmptyState(
                title: "Identity not found",
                message: "This identity doesn’t exist or is no longer available.",
                symbol: "person.crop.circle.badge.questionmark"
            )
            .padding(.top, 120)
            .padding(.horizontal, ModulaLayout.contentInset)
        case .unavailable where profile == nil:
            ModulaEmptyState(
                title: "This identity isn’t available.",
                message: "It may be private, restricted, or no longer shared with you.",
                symbol: "eye.slash"
            )
            .padding(.top, 120)
            .padding(.horizontal, ModulaLayout.contentInset)
        default:
            if let profile {
                // One continuous identity (Andrei, 2026-12-14 video):
                // every route section lands on this same screen, with
                // the matching shelf selected under the same header.
                // Counts used to push a second copy of the cover,
                // Share and the dashboard, and the close button became
                // a back chevron. Sections a non-person identity does
                // not have are absent from its shelves, so they land
                // on its own surface rather than a person's empty room.
                overview(profile)
            } else {
                ProfileSkeleton()
            }
        }
    }

    // MARK: - Overview

    // Crash fix (30 Nov device logs, EXC_BAD_ACCESS stack-guard in
    // swift_getTypeByMangledName under ProfileView.overview / metrics): the overview's single
    // giant nested view type overflowed the main-thread stack while its metadata was demangled
    // (and Debug frames held it all inline). Each block is now its own AnyView-erased subtree.
    private func overview(_ profile: ModulaProfile) -> some View {
        Group {
            if presentation(profile).isPersonal {
                personalOverview(profile)
            } else {
                kindOverview(profile)
            }
        }
        .task(id: profile.id) {
            CreatorImpressionTracker.shared.recordProfile(
                profile.id,
                isOwn: relationship.isManaged,
                previewingAsVisitor: app.profile.visitorPreviewActive,
                app: app
            )
            // Mutual followers are a person's furniture.
            if presentation(profile).isPersonal {
                await loadMutuals(profile)
            }
        }
    }

    /// The established personal surface, behaviour-identical: cover
    /// notch, Focus, mutuals, highlights, the full shelf.
    private func personalOverview(_ profile: ModulaProfile) -> some View {
        LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
            AnyView(hero(profile))

            AnyView(overviewDetails(profile))

            Color.clear.frame(height: 0).id(ProfileIdentityFlow.shelfAnchorID)
                .accessibilityHidden(true)
            Section {
                AnyView(shelfContent(profile))
                    .padding(.horizontal, ModulaLayout.contentInset)
                    .padding(.leading, leadingInteractionInset)
                    .padding(.trailing, trailingInteractionInset)
                    .padding(.top, 8)
            } header: {
                AnyView(shelfBar(profile))
            }
        }
    }

    /// Organisation, team, page or plain unknown: its own architecture
    /// around the same real posts. The shelf does not pin here -- on a
    /// brand or publication page the posts lead and About follows, and
    /// a pinned bar would hang over the sections below it.
    private func kindOverview(_ profile: ModulaProfile) -> some View {
        IdentityKindSurface(
            profile: profile,
            presentation: presentation(profile),
            standing: standing,
            isActing: relationship == .acting,
            followBusy: followBusy,
            topInset: ProfileFullBleedMetrics.windowSafeAreaTop,
            leadingInset: leadingInteractionInset,
            trailingInset: trailingInteractionInset,
            onFollow: { Task { await toggleFollowPrimary(profile) } },
            onShare: { presentShare(profile) },
            onActAs: {
                if let actorID = managedActorID {
                    Task { await app.actingActor.setActingActor(actorId: actorID, handle: profile.handle) }
                }
            },
            onActAsYourself: { app.actingActor.setActingAsPrimary() },
            onCreatePage: { pageEditor = pageTarget(profile) },
            onEditPage: { pageEditor = pageTarget(profile) },
            onManage: { managedIdentity = ownedIdentityRecord },
            onPageTeam: { pageManage = pageTarget(profile) },
            onFollowers: { openSection(.followers) },
            onPosts: { openSection(.posts) },
            onFollowing: { openSection(.following) },
            onAboutIdentity: { showsIdentityAbout = true }
        ) {
            VStack(alignment: .leading, spacing: 8) {
                Color.clear.frame(height: 0).id(ProfileIdentityFlow.shelfAnchorID)
                    .accessibilityHidden(true)
                if shelfTabs.count > 1 {
                    AnyView(shelfBar(profile, pinnedBehaviour: false, inset: false))
                }
                AnyView(shelfContent(profile))
            }
        }
    }

    private func overviewDetails(_ profile: ModulaProfile) -> some View {
            VStack(alignment: .leading, spacing: 14) {
                if app.profile.visitorPreviewActive, isOwnProfile {
                    ProfileVisitorPreviewBanner {
                        app.profile.setVisitorPreview(false)
                    }
                }

                // On-device only and only the owner can see it, so it must never
                // appear in visitor preview, whose job is what others see.
                if isOwnProfile, !app.profile.visitorPreviewActive, !ProfileAvatarOverlayStore.shared.buildingStatus.isEmpty {
                    ProfileBuildingStatusLine(text: ProfileAvatarOverlayStore.shared.buildingStatus) {
                        showsFrames = true
                    }
                    .transition(.opacity)
                }

                if !isExpressive(profile) {
                    ProfileInfoChips(profile: profile)
                        .modulaPageEntrance(delay: 0.04)
                }

                let mutuals = mutualFollowers(profile)
                if !mutuals.isEmpty {
                    ProfileMutualFollowersLine(people: mutuals) {
                        openSection(.followers)
                    }
                    .transition(.opacity)
                }

                if !isExpressive(profile) {
                    AnyView(metrics(profile))
                        .modulaPageEntrance(delay: 0.08)
                }

                AnyView(heroActions(profile))
                    .modulaPageEntrance(delay: 0.1)

                AnyView(monetisationSupportRow(profile))
                    .modulaPageEntrance(delay: 0.11)

                if isExpressive(profile) {
                    IdentityExpressiveCards(
                        profile: profile,
                        isOwn: isOwnProfile && !app.profile.visitorPreviewActive,
                        tint: heroTint,
                        canOpenPosts: shelfSet.canOpen(.posts),
                        canOpenModules: shelfSet.canOpen(.modules),
                        onPosts: { openSection(.posts) },
                        onFollowers: { openSection(.followers) },
                        onFollowing: { openSection(.following) },
                        onModules: { openSection(.modules) },
                        onEdit: { openSection(.edit) })
                    .modulaPageEntrance(delay: 0.115)
                }

                if isOwnProfile, !app.profile.visitorPreviewActive, !strengthDismissed {
                    let strength = ProfileStrength.evaluate(profile)
                    if !strength.isComplete {
                        ProfileStrengthCard(strength: strength, onAction: { step in
                            HapticEngine.shared.play(.selection)
                            if step == .firstPost {
                                app.navigation.flash("Tap + to share your first post", symbol: "square.and.pencil")
                            } else {
                                openSection(.edit)
                            }
                        }, onDismiss: {
                            withAnimation(ModulaEffectGate.reduceMotion(systemReduceMotion) ? nil : .snappy) { strengthDismissed = true }
                            HapticEngine.shared.play(.selection)
                        })
                        .transition(.opacity)
                        .modulaPageEntrance(delay: 0.11)
                    }
                }

                // Levels & badges wait on Greenfield: flag-gated and fed `nil` until a producer exists.
                if FeatureFlagRegistry.isEnabled("profile.progression"), let progression = profileProgression(profile) {
                    ProfileProgressionCard(progression: progression)
                        .modulaPageEntrance(delay: 0.13)
                }

                // The blocks above the tabs, in the order this
                // identity chose in Edit Identity (Andrei,
                // 2026-12-16: "profile widgets like posting
                // activity, etc / Need to edit them"). Only the
                // owner's own device holds that choice, so visitor
                // preview and everyone else keep the standing order.
                ForEach(identityWidgets(profile)) { widget in
                    identityWidgetView(widget, profile)
                }

                // Discover's real suggested people and its real follow
                // action, on the owner's own expressive identity only.
                // The gate is checked before mounting: the rail loads
                // people in its task, so personalisation off or signed
                // out must mean no rail, not a hidden one that fetched.
                if IdentitySuggestedPeopleGate.shouldMount(
                    isExpressive: isExpressive(profile), isOwn: isOwnProfile,
                    visitorPreview: app.profile.visitorPreviewActive,
                    isSignedIn: app.auth.isSignedIn,
                    personalisationOn: ModulaPreferences.showsSuggestedPeople) {
                    ModulaFollowSuggestionsRail()
                }
            }
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.leading, leadingInteractionInset)
            .padding(.trailing, trailingInteractionInset)
            .padding(.top, 14)
            .padding(.bottom, 14)
    }

    /// The visible blocks that have something to show, in the chosen
    /// order. Highlights always mount when shown: their load lives in
    /// the row itself, so gating on loaded stories would never load.
    private func identityWidgets(_ profile: ModulaProfile) -> [IdentityWidget] {
        let layout = isOwnProfile && !app.profile.visitorPreviewActive
            ? widgetMemo.layout(account: accountHandle, handle: profile.handle,
                                revision: widgetRevision)
            : IdentityWidgetLayout()
        let own = isOwnProfile && !app.profile.visitorPreviewActive
        return layout.visible.filter { widget in
            switch widget {
            case .highlights: true
            case .showcase, .creatorStudio: own
            case .yearInReview: own && app.recap.showsEntry
            case .featuredModules: !session.modules.items.isEmpty
            case .pinnedPosts: session.posts.items.contains(where: \.isPinned)
            case .postingActivity:
                session.posts.items.count >= 3 && postingActivity(profile).total >= 3
            case .links: !profile.publicLinks.isEmpty
            }
        }
    }

    /// Round 43: 12-week posting heatmap from the posts already loaded (memoised per profile).
    private func postingActivity(_ profile: ModulaProfile) -> ProfileActivity.Grid {
        ProfileActivity.grid(
            for: String(describing: profile.id),
            posts: session.posts.items.map { (id: $0.id, createdAt: $0.createdAt) }
        )
    }

    /// One block, exactly as it always rendered; only its place and
    /// presence are the owner's to choose.
    private func identityWidgetView(_ widget: IdentityWidget, _ profile: ModulaProfile) -> AnyView {
        switch widget {
        case .highlights:
            AnyView(highlights(profile).modulaPageEntrance(delay: 0.12))
        case .showcase:
            AnyView(ProfileShowcaseShelf().modulaPageEntrance(delay: 0.13))
        case .creatorStudio:
            AnyView(creatorStudioRow.modulaPageEntrance(delay: 0.14))
        case .yearInReview:
            // P20 Year in Review: own identity only; the store decides
            // visibility (December, or once a recap exists).
            AnyView(RecapEntryCard(year: app.recap.currentYear) {
                showsRecap = true
            }
            .modulaPageEntrance(delay: 0.135))
        case .featuredModules:
            AnyView(ProfileFeaturedModulesRow(
                products: session.modules.items,
                installedIDs: app.catalogue.installedIDs,
                showsSeeAll: shelfSet.canOpen(.modules),
                onOpen: openModule,
                onSeeAll: { openSection(.modules) }
            )
            .modulaPageEntrance(delay: 0.14))
        case .pinnedPosts:
            AnyView(ProfilePinnedRail(posts: Array(session.posts.items.filter(\.isPinned).prefix(6)))
                .modulaPageEntrance(delay: 0.15))
        case .postingActivity:
            AnyView(ProfileActivityGridView(grid: postingActivity(profile))
                .modulaPageEntrance(delay: 0.16))
        case .links:
            AnyView(linksPreviewSection(profile))
        }
    }

    /// Own-profile entry point for the Studio: create, reply, analytics
    /// and earnings in one place.
    private var creatorStudioRow: some View {
        Button {
            HapticEngine.shared.play(.navigation)
            app.navigation.open(.creatorStudio)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "chart.line.uptrend.xyaxis")
                    .foregroundStyle(.primary)
                    .frame(width: 28, height: 28)
                    .background(app.appearance.liveAccent.opacity(0.12), in: Circle())
                VStack(alignment: .leading, spacing: 1) {
                    Text("Creator Studio").font(.subheadline.weight(.semibold))
                    Text("Create, reply, analytics and earnings").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous), interactive: true)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("profile.creator-studio")
    }

    private func hero(_ profile: ModulaProfile) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            heroMedia(profile)
            if isExpressive(profile) {
                // Full width under the overlapping image, so the larger
                // name has room for long names and handles.
                ProfileIdentityBlock(profile: profile, showsFollowsYou: relationship.showsStrangerActions, part: .name, expressive: true)
                    .padding(.horizontal, ModulaLayout.contentInset)
                    .padding(.leading, leadingInteractionInset)
                    .padding(.trailing, trailingInteractionInset)
                    .padding(.top, 6)
            }
            ProfileIdentityBlock(profile: profile, showsFollowsYou: relationship.showsStrangerActions, part: .details)
                .padding(.horizontal, ModulaLayout.contentInset)
                .padding(.leading, leadingInteractionInset)
                .padding(.trailing, trailingInteractionInset)
                .padding(.top, 10)
            // The person side only: "Affiliated with", from the DTO's
            // displayable rows. A page is its own architecture now,
            // not extras bolted into this layout.
            if !profile.affiliations.isEmpty {
                AffiliationsLineSection(affiliations: profile.affiliations)
                    .padding(.horizontal, ModulaLayout.contentInset)
                    .padding(.leading, leadingInteractionInset)
                    .padding(.trailing, trailingInteractionInset)
                    .padding(.top, 12)
            }
        }
        .padding(.top, 0)
        .accessibilitySortPriority(100)
    }

    /// Stretchy/parallax cover with the avatar nested in its concave notch. The mascot
    /// sits at the trailing end of the avatar row, below the banner, so it never collides
    /// with the avatar, the seam, or the handle.
    private func heroMedia(_ profile: ModulaProfile) -> some View {
        let avatarSize = ProfileIdentityMetrics.avatarSize(sizeClass: sizeClass)
        let coverHeight = ProfileFullBleedMetrics.coverHeight(
            sizeClass: sizeClass, safeAreaTop: ProfileFullBleedMetrics.windowSafeAreaTop,
            accessibility: profileTypeSize.isAccessibilitySize)
        return VStack(alignment: .leading, spacing: 0) {
            // Same header as Edit Identity: the avatar nests in a notch cut into the cover.
            ProfileCover(
                coverURL: profile.coverURL,
                coverColour: profile.coverColour,
                tint: heroTint,
                scrollProgress: headerProgress,
                // At rest the cover sits at the scroll view's true top,
                // so its resting offset is the default 0.
                pocketCenterX: ModulaLayout.contentInset + avatarSize / 2,
                pocketRadius: ProfileIdentityMetrics.carveRadius(avatarSize: avatarSize),
                onTap: { openCoverViewer(profile) },
                contextActions: ProfileContextActions.coverMenu(isOwn: isOwnProfile, hasCover: profile.coverURL != nil),
                onContextAction: { handleContextAction($0, profile: profile) }
            )
            // Avatar in the notch at bottom-left; name, badges and @handle sit to its right,
            // just under the cover edge (compact header).
            ZStack(alignment: .topLeading) {
                ProfileAvatarPocket(
                    profile: profile,
                    tint: heroTint,
                    onTap: { openAvatarViewer(profile) },
                    onStoryTap: { openProfileStory(profile) },
                    storyRing: storyRing(for: profile),
                    contextActions: avatarActions(profile),
                    onContextAction: { handleContextAction($0, profile: profile) }
                )
                // Rigid, like Edit Identity: the avatar never scales or shifts, so it stays seated in
                // its notch on pull-down and scroll for own and other profiles alike. The old
                // bottom-anchored shrink (driven by a `.global` frame) slid the photo down out of the
                // cut-out. It only fades as it slides under the header (the bar avatar takes over),
                // driven by the scroll offset, so it behaves the same pushed or in the sheet.
                .opacity(heroAvatarOpacity)

                if !isExpressive(profile) {
                    ProfileIdentityBlock(profile: profile, showsFollowsYou: relationship.showsStrangerActions, part: .name)
                        .padding(.leading, ModulaLayout.contentInset + avatarSize + 12)
                        .padding(.trailing, ModulaLayout.contentInset + trailingInteractionInset)
                        .padding(.top, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                // The Thought bubble, anchored above the identity
                // picture and separate from Focus. It renders nothing
                // at all until the server capabilities and thought
                // reads succeed (draft server PR #559, not live), so
                // this changes no identity today. Visitor preview is
                // left out entirely: the authenticated read would show
                // the owner their own private thought and call it what
                // a visitor sees.
                if !(app.profile.visitorPreviewActive && isOwnProfile) {
                    ThoughtIdentityBubble(actorID: profile.actorID, isOwn: isOwnProfile)
                        .padding(.leading, ModulaLayout.contentInset + 28)
                        .offset(y: -124)
                        .zIndex(2)
                }
            }
            // The pull's morph, answered below the cover too: avatar and
            // name grow two and a half percent about their own corner as
            // the cover stretches, and settle with its bounce. Visual
            // only -- no layout, no state per frame, and the avatar's
            // centre moves about a point, so it never leaves its notch.
            // Their resting place is the cover's bottom edge, so the
            // pull is how far that edge has come down.
            .visualEffect { [coverHeight, systemReduceMotion] content, proxy in
                let pull = max(0, proxy.frame(in: .scrollView).minY - coverHeight)
                let scale = ProfileScrollMath.heroScale(pull: pull, reduceMotion: systemReduceMotion)
                return content.scaleEffect(x: scale, y: scale, anchor: .topLeading)
            }
        }
    }

    private func avatarActions(_ profile: ModulaProfile) -> [ModulaContextAction] {
        var actions = ProfileContextActions.avatarMenu(isOwn: isOwnProfile, hasPhoto: profile.avatarURL != nil)
        if isOwnProfile {
            actions.insert(
                ModulaContextAction(id: "frames", title: "Frames & status", systemImage: "person.crop.circle.badge.checkmark"),
                at: 0
            )
        }
        return actions
    }

    private func heroActions(_ profile: ModulaProfile) -> some View {
        ProfileHeroActions(
            // Managed identities get Share, never Follow / Message.
            isOwn: relationship.isManaged,
            tint: heroTint,
            followTitle: profile.followState.title,
            isFollowing: profile.isFollowing,
            followBusy: followBusy,
            messageTitle: messageActionTitle,
            onEdit: { openSection(.edit) },
            onShare: { presentShare(profile) },
            onCode: {
                showsModulaCode = true
                HapticEngine.shared.play(.selection)
            },
            onFollow: {
                Task { await toggleFollowPrimary(profile) }
            },
            onMessage: { openMessaging(for: profile) },
        )
        .accessibilitySortPriority(90)
    }

    // MARK: - Creator monetisation (P2)

    /// Subscribe / Tip row on other people's profiles; a dashboard link on
    /// your own (the dashboard states its own disabled state). The payment
    /// buttons show only when the status says payments can actually be
    /// accepted — monetisation on, provider configured, publishable key
    /// sent (audit 17; a loaded status alone used to reveal them while
    /// paid features were off). Whether this creator has monetisation
    /// enabled is still enforced by the server when the fan acts: there is
    /// no per-creator probe.
    @ViewBuilder
    private func monetisationSupportRow(_ profile: ModulaProfile) -> some View {
        Group {
            if isOwnProfile {
                Button {
                    app.navigation.open(.settings(.monetisation(.dashboard)))
                    HapticEngine.shared.play(.navigation)
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "heart.circle")
                        Text("Monetisation")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Text("Subscriptions, tips and gifts")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.right")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 6)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("profile.monetisation.dashboard")
            } else if relationship.showsStrangerActions, let status = monetisationStatus, status.canAcceptPayments {
                HStack(spacing: 10) {
                    if !status.tiers.isEmpty {
                        Button {
                            monetisationSheet = .subscribe(tiers: status.tiers, viewerSubscription: myMonetisationSubscription, currency: status.currency)
                            HapticEngine.shared.play(.selection)
                        } label: {
                            Label(
                                myMonetisationSubscription?.viewerStatusLabel ?? "Subscribe",
                                systemImage: myMonetisationSubscription?.status == "active" ? "star.fill" : "star"
                            )
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: 44)
                        }
                        .modulaPrimaryCTA()
                        .accessibilityIdentifier("profile.subscribe.cta")
                    }
                    Button {
                        monetisationSheet = .tip(currency: status.currency)
                        HapticEngine.shared.play(.selection)
                    } label: {
                        Label("Send a tip", systemImage: "heart")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .frame(minHeight: 44)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("profile.tip.cta")
                }
            }
        }
        .task(id: profile.handle) {
            monetisationStatus = nil
            myMonetisationSubscription = nil
            await loadMonetisationState(for: profile)
        }
    }

    private func loadMonetisationState(for profile: ModulaProfile) async {
        guard app.auth.isSignedIn, !profile.handle.isEmpty else { return }
        do {
            async let statusValue = MonetisationService(client: app.client).status()
            async let mineValue = MonetisationService(client: app.client).mySubscriptions()
            let loaded = try await (statusValue, mineValue)
            monetisationStatus = loaded.0
            myMonetisationSubscription = loaded.1
                .filter(\.isLive)
                .first { $0.creatorHandle == profile.handle }
        } catch {
            // 404 = P2 not live yet; any other failure also hides the row.
            monetisationStatus = nil
            myMonetisationSubscription = nil
        }
    }

    // MARK: - Highlights / mutuals / links

    @ViewBuilder
    private func highlights(_ profile: ModulaProfile) -> some View {
        let items = highlightItems(profile)
        // A lone "+ New" isn't a highlights row; show it only beside real stories.
        Group {
            if items.contains(where: { $0.id != "new" }) {
                ProfileHighlightsRow(items: items, tint: heroTint, reorderable: isOwnProfile, orderKey: profile.handle)
            }
        }
        .task(id: profile.handle) { await app.stories.loadHighlights(handle: profile.handle) }
        .sheet(item: $openHighlight) { ref in
            Group {
                StoryHighlightSheet(highlightID: ref.id, ownerHandle: profile.handle) { editingHighlight = ref }
            }
            .modulaSheetStyle()
        }
        .sheet(item: $editingHighlight) { ref in
            Group {
                StoryHighlightEditor(highlightID: ref.id.hasPrefix("new:") ? nil : ref.id, ownerHandle: profile.handle)
            }
            .modulaSheetStyle()
        }
    }

    private func highlightItems(_ profile: ModulaProfile) -> [ProfileHighlightItem] {
        var items: [ProfileHighlightItem] = []
        if let group = app.stories.groups.first(where: { $0.author.id == profile.id || $0.author.handle == profile.handle }),
           group.hasStories, !group.isComposerPlaceholder {
            items.append(ProfileHighlightItem(
                id: "live",
                title: "Story",
                symbol: "play.fill",
                imageURL: profile.avatarURL,
                initials: profile.initials,
                action: { openProfileStory(profile) }
            ))
        }
        // Saved highlights from `GET /v1/profiles/:handle/highlights` (only when advertised).
        for highlight in app.stories.highlights(for: profile.handle) {
            items.append(ProfileHighlightItem(
                id: "highlight:\(highlight.id)",
                title: highlight.title,
                symbol: highlight.coverURL == nil ? "sparkles" : nil,
                imageURL: highlight.coverURL,
                initials: String(highlight.title.prefix(2)).uppercased(),
                action: { openHighlight = StoryHighlightRef(id: highlight.id) }
            ))
        }
        // "New" only when highlights + archive are advertised (no dead "coming soon" tile).
        if isOwnProfile, app.stories.capabilities.highlights, app.stories.capabilities.archive {
            items.append(ProfileHighlightItem(
                id: "new",
                title: "New",
                symbol: "plus",
                action: {
                    editingHighlight = StoryHighlightRef(id: "new:\(UUID().uuidString)")
                }
            ))
        }
        return items
    }

    /// No Greenfield producer for levels/badges yet (see PR backend gaps), so this is always nil.
    private func profileProgression(_ profile: ModulaProfile) -> ProfileProgression? { nil }

    private func mutualFollowers(_ profile: ModulaProfile) -> [ModulaProfile] {
        guard relationship.showsStrangerActions, let accountHandle else { return [] }
        let mine = app.profile.session(for: .me, handleHint: accountHandle).following.items
        let theirs = session.followers.items
        guard !mine.isEmpty, !theirs.isEmpty else { return [] }
        // Speed (round 15): this ran on every body pass — and scrolling the header re-runs the body —
        // lower-casing and hashing both lists each time. Memoised on the lists' identity.
        let key = ProfileMutualsMemo.Key(mine: mine.count, mineLast: mine.last?.id, theirs: theirs.count,
                                         theirsFirst: theirs.first?.id, theirsLast: theirs.last?.id, viewer: accountHandle)
        return mutualsMemo.value(for: key) {
            let followed = Set(mine.map { $0.handle.lowercased() })
            return theirs.filter {
                followed.contains($0.handle.lowercased())
                    && $0.handle.caseInsensitiveCompare(accountHandle) != .orderedSame
            }
        }
    }

    /// First page of my following + their followers → "Followed by …" (real data).
    private func loadMutuals(_ profile: ModulaProfile) async {
        guard relationship.showsStrangerActions, app.auth.isSignedIn, let accountHandle else { return }
        await app.profile.loadFollowingIfNeeded(.me, handle: accountHandle)
        await app.profile.loadFollowersIfNeeded(identity, handle: profile.handle)
    }

    @ViewBuilder
    private func linksPreviewSection(_ profile: ModulaProfile) -> some View {
        let links = Array(profile.publicLinks.prefix(3))
        if !links.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                ProfilePreviewHeader(title: "Links", showsSeeAll: profile.publicLinks.count > 3) {
                    openSection(.links)
                }
                VStack(spacing: 0) {
                    ForEach(links) { link in
                        linkRow(link)
                            .padding(.horizontal, 14)
                        if link.id != links.last?.id {
                            Divider().padding(.leading, 54)
                        }
                    }
                }
                .padding(.vertical, 4)
                .modulaGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: false)
            }
            .accessibilityIdentifier("profile.links")
        }
    }

    // MARK: - Sticky shelf (Posts / Media / Modules / Saved·Liked)

    private var contentShelfTabs: [ProfileShelfTab] {
        // A non-person identity carries posts and media alone,
        // whatever built-ins were materialised for its actor: no
        // modules (no identity-to-products read), no saved (the
        // account's library), no reels shelf of its own.
        if let profile, !presentation(profile).isPersonal {
            var keys = presentation(profile).shelfKeys.compactMap(ProfileShelfTab.init(rawValue:))
            if picturesShelfSupplied(profile), !keys.contains(.pictures) {
                keys.append(.pictures)
            }
            // Featured modules the DTO really names, resolved
            // against the catalogue by the same shelf a person uses.
            // No identity-to-products read exists, so a bare count
            // alone never opens an empty Modules tab.
            if !profile.featuredModuleIds.isEmpty, !keys.contains(.modules) {
                keys.append(.modules)
            }
            return keys
        }
        // DESIGN §10.4: when the server sends the profile's tab set, the
        // built-in shelves follow it (order + hidden); the canonical
        // fallback applies only when the field is absent (older server).
        guard let dtoTabs = profile?.tabs, !dtoTabs.isEmpty else {
            return ProfileShelfTab.visible(isOwnProfile: isShelfOwner)
        }
        var derived: [ProfileShelfTab] = []
        for tab in profile?.resolvedTabs ?? [] where tab.isBuiltin && !tab.hidden {
            switch tab.builtinKey {
            case "posts": derived.append(.posts)
            case "media": derived.append(.media)
            case "video": derived.append(.reels)
            case "modules": derived.append(.modules)
            case "saved": if isShelfOwner { derived.append(.saved) }
            case "pictures":
                // Server #558: the built-in alone is not enough. The
                // shelf joins the bar only once the capability and
                // the history read both succeeded for this identity,
                // so it can never be a dead tab.
                if let profile, identityMediaStore.isLoaded(for: profile.id) {
                    derived.append(.pictures)
                }
            default: break
            }
        }
        // Every built-in hidden is a real choice, not an empty field:
        // nothing is invented back into the bar. The people shelves
        // still stand, and the owner reaches a hidden built-in by
        // its count.
        return derived
    }

    /// The primary, seeing their own identity as themselves.
    /// Visitor preview is what others see, so Saved and a hidden
    /// built-in's transient door close with it.
    private var isShelfOwner: Bool { isOwnProfile && !app.profile.visitorPreviewActive }

    /// The server supplied a visible pictures built-in and its
    /// history really loaded. Both, or no shelf.
    private func picturesShelfSupplied(_ profile: ModulaProfile) -> Bool {
        identityMediaStore.isLoaded(for: profile.id)
            && (profile.tabs ?? []).contains {
                $0.isBuiltin && $0.builtinKey == "pictures" && !$0.hidden
            }
    }

    /// Who the viewer is to this identity's pictures. Visitor
    /// preview is neither the owner's editor nor a stranger's
    /// report, so it stands with the managed identities.
    private var pictureStanding: IdentityPictureStanding {
        if relationship == .other { return .other }
        if relationship == .primary, !app.profile.visitorPreviewActive {
            return .primaryOwner
        }
        return .managed
    }

    /// Real modules, by any fact the client holds: the server count,
    /// featured ids, or products already resolved.
    private func hasRealModules(_ profile: ModulaProfile) -> Bool {
        profile.moduleCount > 0 || !profile.featuredModuleIds.isEmpty
            || !session.modules.items.isEmpty
    }

    private var shelfSet: ProfileShelfSet {
        guard let profile else {
            return ProfileIdentityFlow.shelfSet(content: contentShelfTabs, isPersonal: true,
                                                hasLinks: false, isOwner: false, hasRealModules: false)
        }
        return ProfileIdentityFlow.shelfSet(
            content: contentShelfTabs,
            isPersonal: presentation(profile).isPersonal,
            hasLinks: !profile.publicLinks.isEmpty,
            isOwner: isShelfOwner,
            hasRealModules: hasRealModules(profile),
            followingCount: profile.followingCount)
    }


    /// The bar itself: the identity's chosen content shelves,
    /// exactly as the server sent them, plus the people shelves a
    /// count opens. A hidden built-in never joins it, for anyone.
    private var shelfTabs: [ProfileShelfTab] { shelfSet.bar }
    /// Custom (non-built-in) tabs from the DTO, in strip order. Empty when
    /// the server sent no tab set — the strip is then exactly the shelves.
    private func customTabs(_ profile: ModulaProfile) -> [ProfileTabDto] {
        // Custom-tab WRITES are the primary's (the tab routes key on
        // the session actor), but the DTO's tab set is this actor's
        // own, hidden rows already withheld from non-owners by the
        // server. A team or organisation therefore shows the custom
        // tabs it really has; it just cannot edit them from here.
        return profile.tabs?.filter { !$0.isBuiltin && !$0.hidden }
            .sorted { $0.position != $1.position ? $0.position < $1.position : $0.id < $1.id } ?? []
    }

    @State private var shelfPinned = false

    /// The shelf on show. A brand page opens on its media when real
    /// media exists -- the same loaded posts, presented media-first --
    /// and only until the person chooses a shelf themselves.
    private func selectedShelf(_ profile: ModulaProfile) -> ProfileShelfTab {
        let set = shelfSet
        if let transientShelf, set.canOpen(transientShelf) { return transientShelf }
        if !shelfChosenByUser {
            // A deep link or an older route to followers, modules and
            // the rest selects that shelf here; it never pushes a
            // copy, and it never un-hides a built-in for a visitor.
            if let routed = ProfileIdentityFlow.shelf(for: section), set.canOpen(routed) {
                return routed
            }
            let items = session.posts.items.isEmpty ? session.overviewPreviewPosts : session.posts.items
            let initial = ProfileShelfTab(rawValue: presentation(profile).initialShelfKey(
                hasMedia: items.contains(where: \.hasMedia))) ?? .posts
            if set.bar.contains(initial) { return initial }
        }
        return set.bar.contains(shelf) ? shelf : (set.bar.first ?? .followers)
    }

    /// The routed opening, once per route and only over a loaded
    /// profile: the store's unavailable state (a refused read with
    /// nothing cached), a not-found and a failure with no profile
    /// have no shelf to land on, and a person who already chose a
    /// shelf is never yanked back. A private profile the server did
    /// return is not separately gated here.
    private func landOnRoutedShelfIfNeeded() {
        let key = taskKey
        guard landedRouteKey != key, profile != nil, !shelfChosenByUser,
              let target = ProfileIdentityFlow.initialLanding(
                section: section, set: shelfSet,
                loadState: session.loadState, hasProfile: profile != nil)
        else { return }
        landedRouteKey = key
        if !shelfSet.bar.contains(target) { transientShelf = target }
        shelfScrollAnimated = false
        shelfScrollRequest += 1
    }

    private func shelfTitle(_ tab: ProfileShelfTab) -> String {
        switch tab {
        case .posts: shelfChoice.posts.tabTitle
        case .media: shelfChoice.media.tabTitle
        default: tab.title
        }
    }

    private func chooseShelf(_ change: (inout IdentityShelfChoice) -> Void, profile: ModulaProfile) {
        var choice = shelfChoice
        change(&choice)
        shelfChoice = choice
        IdentityShelfChoiceStore.save(choice, account: accountHandle, handle: profile.handle)
        HapticEngine.shared.play(.selection)
    }

    /// A bar shelf chosen by its word or by its dropdown: the same
    /// landing either way, so a view picked from an unselected tab
    /// is the view on show, never a change made out of sight.
    private func selectShelf(_ tab: ProfileShelfTab) {
        selectedCustomTab = nil
        transientShelf = nil
        shelfChosenByUser = true
        withAnimation(ModulaEffectGate.reduceMotion(systemReduceMotion)
                        ? nil : .spring(response: 0.34, dampingFraction: 0.82)) {
            shelf = tab
        }
    }

    /// This identity's submenu arrangement for one tab, re-read
    /// when the editor bumps the revision.
    private func submenu(_ tab: ProfileShelfTab, handle: String) -> IdentityTabSubmenuCustomisation {
        _ = submenuRevision
        return IdentityTabSubmenuStore.load(account: accountHandle, handle: handle, shelf: tab)
    }

    /// A standing choice the submenus still name, with the one
    /// shared sort answering to the shelf on show alone (see
    /// `IdentityShelfChoice.reconciled`).
    private func reconciled(_ choice: IdentityShelfChoice, handle: String,
                            active: ProfileShelfTab) -> IdentityShelfChoice {
        choice.reconciled(posts: submenu(.posts, handle: handle),
                          media: submenu(.media, handle: handle),
                          active: active)
    }

    /// Tapping an unselected Posts or Media tab lands on its
    /// default view and sort, as the submenu editor promises.
    private func applySubmenuDefault(_ tab: ProfileShelfTab, profile: ModulaProfile) {
        guard tab == .posts || tab == .media else { return }
        let customisation = submenu(tab, handle: profile.handle)
        var choice = shelfChoice
        if tab == .posts { choice.posts = customisation.defaultView }
        else { choice.media = customisation.defaultView }
        choice.sort = customisation.defaultSort
        shelfChoice = choice
        IdentityShelfChoiceStore.save(choice, account: accountHandle, handle: profile.handle)
    }

    /// The dropdown under a tab's own chevron (Andrei, 2026-12-16:
    /// "I'm not seeing any dropdown on the profile like on X").
    /// Only what the identity posts route can really answer, in the
    /// same remembered choice the trailing View entry writes, so
    /// the two can never disagree: Media is all media, photos or
    /// videos, and the tab renames itself to the choice; Posts is
    /// all or text posts. Both carry the named sort, because both
    /// queries apply the one shared sort -- recent, or most liked
    /// only where the server confirms it applied that exact view
    /// and order, an honest unavailable shelf until then, never a
    /// re-sorted recent page, with Recent first reachable in the
    /// same dropdown. No Highlights, no Replies, no livestreams: no
    /// producer or field stands behind them (see
    /// IdentityTabDropdownPolicy). Layout, grid size and the
    /// view's address stay in View, beside Edit.
    private func tabDropdown(_ tab: ProfileShelfTab, profile: ModulaProfile) -> IdentityShelfMenu? {
        guard !IdentityTabDropdownPolicy.views(for: tab).isEmpty else { return nil }
        let customisation = submenu(tab, handle: profile.handle)
        let views = customisation.visibleViews
        let current = tab == .posts ? shelfChoice.posts : shelfChoice.media
        var sections: [IdentityShelfMenu.Section] = [
            .init(id: "show", title: nil, options: views.map { view in
                .init(id: view.rawValue, title: view.menuTitle, symbol: view.symbol,
                      selected: view == current) {
                    chooseShelf({ choice in
                        if tab == .posts { choice.posts = view } else { choice.media = view }
                    }, profile: profile)
                    selectShelf(tab)
                }
            }),
        ]
        let sorts = customisation.visibleSorts
        if !sorts.isEmpty {
            sections.append(.init(id: "sort", title: "Sort by", options: sorts.map { sort in
                .init(id: sort.rawValue, title: sort.title, symbol: sort.symbol,
                      selected: sort == shelfChoice.sort) {
                    chooseShelf({ $0.sort = sort }, profile: profile)
                    selectShelf(tab)
                }
            }))
        }
        return IdentityShelfMenu(sections: sections,
                                 accessibilityValue: shelfChoice.sort.title)
    }

    /// The real options of the shelf on show, in one named View
    /// menu: what to show and the named sort for the two shelves
    /// that have them, the posts layout on Posts alone, the grid
    /// size wherever a grid is really under the row (Posts in grid,
    /// Media, Reels -- the size those grids already read), and the
    /// address of the view. A shelf with nothing to honour gets no
    /// View entry at all.
    private func shelfMenu(_ tab: ProfileShelfTab, profile: ModulaProfile) -> IdentityShelfMenu? {
        var sections: [IdentityShelfMenu.Section] = []
        var currentView: IdentityPostView?
        if tab == .posts || tab == .media {
            let customisation = submenu(tab, handle: profile.handle)
            let views = customisation.visibleViews
            let current = tab == .posts ? shelfChoice.posts : shelfChoice.media
            currentView = current
            sections.append(.init(id: "show", title: "Show", options: views.map { view in
                .init(id: view.rawValue, title: view.menuTitle, symbol: view.symbol,
                      selected: view == current) {
                    chooseShelf({ choice in
                        if tab == .posts { choice.posts = view } else { choice.media = view }
                    }, profile: profile)
                }
            }))
            sections.append(.init(id: "sort", title: "Sort by", options: customisation.visibleSorts.map { sort in
                .init(id: sort.rawValue, title: sort.title, symbol: sort.symbol,
                      selected: sort == shelfChoice.sort) {
                    chooseShelf({ $0.sort = sort }, profile: profile)
                }
            }))
        }
        if tab == .posts {
            sections.append(.init(id: "layout", title: "Layout", options: ProfilePostLayout.allCases.map { layout in
                .init(id: "layout-\(layout.rawValue)", title: layout.title, symbol: layout.symbol,
                      selected: layout == postLayoutChoice,
                      identifier: "profile.posts.layout.\(layout.title)") {
                    postLayout.wrappedValue = layout
                    HapticEngine.shared.play(.selection)
                }
            }))
        }
        if tab == .media || tab == .reels || (tab == .posts && postLayoutChoice == .grid) {
            // The standing device-wide tile size every media grid
            // reads; only the layout above is per identity.
            sections.append(.init(id: "grid-size", title: "Grid size", options: ModulaGridSize.allCases.map { size in
                .init(id: "grid-size-\(size.rawValue)", title: size.title,
                      symbol: "square.grid.3x3.square",
                      selected: size.rawValue == gridSizeRaw,
                      identifier: "profile.posts.grid-size.\(size.rawValue)") {
                    gridSizeRaw = size.rawValue
                    HapticEngine.shared.play(.selection)
                }
            }))
        }
        if let currentView {
            sections.append(.init(id: "link", title: nil, options: [
                .init(id: "copy-link", title: "Copy link to this view", symbol: "link",
                      selected: false) {
                    UIPasteboard.general.string = ModulaShareLink
                        .link("profile", profile.routeID, currentView.section.rawValue).absoluteString
                    withAnimation { copiedBanner = true }
                    HapticEngine.shared.play(.confirmation)
                    Task {
                        try? await Task.sleep(for: .seconds(1.4))
                        await MainActor.run { withAnimation { copiedBanner = false } }
                    }
                },
            ]))
        }
        return sections.isEmpty ? nil : IdentityShelfMenu(sections: sections)
    }

    /// What the View entry says is on show, in words.
    private func shelfViewValue(_ tab: ProfileShelfTab) -> String {
        let size = (ModulaGridSize(rawValue: gridSizeRaw) ?? .standard).title
        switch tab {
        case .posts:
            return postLayoutChoice == .grid
                ? "\(shelfChoice.posts.tabTitle), Grid, \(size)"
                : "\(shelfChoice.posts.tabTitle), \(postLayoutChoice.title)"
        case .media: return "\(shelfChoice.media.tabTitle), Grid, \(size)"
        case .reels: return "Reels, Grid, \(size)"
        default: return tab.title
        }
    }

    private func shelfBar(_ profile: ModulaProfile, floating: Bool = false,
                          pinnedBehaviour: Bool = true, inset: Bool = true) -> some View {
        let tabs = shelfTabs
        let customs = customTabs(profile)
        let selected = selectedShelf(profile)
        let selection = IdentityTextTabs.selected(
            shelf: selected, shelves: tabs,
            customID: selectedCustomTab?.id, customs: customs)
        // The shelf whose options the View entry may offer: none
        // while a custom tab is on show, so Posts options never
        // stand over somebody else's content. The owner's hidden
        // built-in, opened transiently, keeps its real options.
        let contentShelf: ProfileShelfTab? = {
            switch selection {
            case .custom: return nil
            case .shelf, nil: return selected
            }
        }()
        let viewMenu = contentShelf.flatMap { shelfMenu($0, profile: profile) }
        let stickTop = ProfileFullBleedMetrics.windowSafeAreaTop + 44
        // One line while the words fit one. At accessibility text
        // sizes View and Edit would squeeze the tabs into a slot
        // too narrow to read, so the actions take their own line
        // under the full-width row; the measured height below is
        // what the header backdrop and the shelf landing read, so
        // the taller bar is accounted for, pinned or not.
        let layout = profileTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            // One row of words: the shelves, then the identity's
            // real custom tabs from the server DTO, exactly one
            // selected. The words scroll inside their own slot;
            // they never slide under View or Edit.
            IdentityShelfTabBar(
                entries: IdentityTextTabs.entries(
                    shelves: tabs, shelfTitle: { shelfTitle($0) }, customs: customs),
                selected: selection,
                // The viewer's full-strength accent: the identity
                // tint could be a washed cover colour the underline
                // vanished into (2026-12-15 video).
                accent: app.appearance.liveAccent,
                onSelect: { choice in
                    switch choice {
                    case .shelf(let tab):
                        applySubmenuDefault(tab, profile: profile)
                        selectShelf(tab)
                    case .custom(let id):
                        guard let tab = customs.first(where: { $0.id == id }) else { return }
                        selectedCustomTab = tab
                    }
                    HapticEngine.shared.play(.selection)
                },
                // Posts and Media carry their chevron in the row,
                // selected or not; every other word stands plain.
                dropdown: { tabDropdown($0, profile: profile) })
                .spatialGesturePriority()
                .frame(maxWidth: .infinity, alignment: .leading)

            // View and Edit as plain words beside the tabs, in
            // their own reserved slot: the tab scroll view can
            // never run under them, and they paint nothing, so the
            // page and the pinned progressive blur show through
            // (Andrei, 2026-12-16: "Don't use view and edit as
            // buttons"). Absent altogether when neither applies,
            // so a shelf with no options and no owner is the tabs alone.
            if viewMenu != nil || isShelfOwner {
                HStack(spacing: 4) {
                    if let contentShelf, let viewMenu {
                        IdentityShelfViewButton(menu: viewMenu, value: shelfViewValue(contentShelf))
                    }

                    // The primary, as themselves, alone: visitor
                    // preview is what others see, so the editor
                    // door closes with it, and a managed identity
                    // never borrows the primary's tab writes.
                    if isShelfOwner {
                        Button {
                            showsTabEditor = true
                        } label: {
                            IdentityShelfTextActionLabel(title: "Edit")
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Edit Tabs")
                        .accessibilityHint("Add, reorder, hide or rename tabs")
                        .accessibilityIdentifier("profile.tabs.edit")
                    }
                }
                .fixedSize()
            }
        }
        .padding(.horizontal, inset ? ModulaLayout.contentInset : 0)
        .padding(.leading, inset ? leadingInteractionInset : 0)
        .padding(.trailing, inset ? trailingInteractionInset : 0)
        // The one hairline under the words, behind the selected
        // underline so the accent stands whole. The bar itself
        // paints no capsule, glass or blur: in the scroll it rests
        // on the page, and pinned the header backdrop already holds
        // at full strength through its whole measured height
        // (opaque under Reduce Transparency), so the floating copy
        // stays legible over the posts in both schemes and on the
        // identity panel's frost.
        .background(alignment: .bottom) {
            // No hard line on the floating copy: the progressive
            // blur under it is the edge (2026-12-15).
            if !floating {
                Rectangle()
                    .fill(Color.primary.opacity(0.12))
                    .frame(height: 0.5)
                    .accessibilityHidden(true)
            }
        }
        // The in-scroll bar only reports whether it has reached the pin line; once pinned, a
        // copy is drawn outside the ScrollView (above a real blur strip) and this one hides.
        // A material inside the scroll content could not blur the posts scrolling under it.
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { minY in
            guard pinnedBehaviour, !floating else { return }
            let pinned = minY <= stickTop + 2
            if pinned != shelfPinned { shelfPinned = pinned }
        }
        .opacity(!pinnedBehaviour || floating || !shelfPinned ? 1 : 0)
        // The hidden in-scroll copy must never take a tap meant
        // for the floating row above it.
        .allowsHitTesting(!pinnedBehaviour || floating || !shelfPinned)
        // No manual pin offset, and no top content margin for the pinned
        // section header to rest at: this copy only reports its real
        // position and hides at the pin line, where the floating copy
        // above the scroll view takes over at status bar + 44. Where the
        // invisible pinned header itself parks cannot move either copy.
        .zIndex(1)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("profile.tabs")
        // The measured row -- 48 points, taller at accessibility
        // text sizes -- is the number the header backdrop and the
        // shelf landing read.
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height in
            if height > 0, abs(height - shelfBarHeight) > 0.5 { shelfBarHeight = height }
        }
    }

    @ViewBuilder
    private func shelfContent(_ profile: ModulaProfile) -> some View {
        // The fresh DTO, not the copy tapped earlier: an editor
        // rename or retarget is what renders after the re-read.
        if let id = selectedCustomTab?.id,
           let custom = customTabs(profile).first(where: { $0.id == id }) {
            return AnyView(ProfileCustomTabContent(tab: custom).id(custom.id).modulaPlainEmptyStates())
        }
        let selected = selectedShelf(profile)
        return AnyView(VStack(alignment: .leading, spacing: 8) {
            if !shelfSet.bar.contains(selected) {
                Label("\(selected.title) is hidden on your identity", systemImage: "eye.slash")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("profile.shelf.transient")
            }
            Group {
            switch selected {
            case .posts, .media, .reels: postsShelf(profile, shelf: selected)
            case .replies:
                // Stub: profile posts carry no reply/parent field, so replies can't be listed yet.
                ModulaEmptyState(title: "Replies", message: "Replies by this identity will show here.", symbol: "arrowshape.turn.up.left")
                    .padding(.vertical, 8)
            case .modules: modulesTab(profile)
            case .followers: peopleSection(kind: .followers, profile: profile, embedded: true)
            case .following: peopleSection(kind: .following, profile: profile, embedded: true)
            case .connections: connectionsSection(profile, embedded: true)
            case .links: linksTab(profile)
            case .pictures:
                IdentityPicturesShelf(
                    profile: profile, store: identityMediaStore,
                    standing: pictureStanding)
            case .saved: savedShelf
            case .liked: likedShelf
            }
            }
        }
        .id("\(selected.rawValue)|\(shelfChoice.query(for: selected)?.key ?? "")")
        .transition(ModulaEffectGate.reduceMotion(systemReduceMotion) ? .opacity : .asymmetric(
            insertion: .opacity.combined(with: .offset(y: 10)),
            removal: .opacity
        ))
        // No swipe-to-switch: horizontal gestures belong to post carousels / media; tabs switch by tap.
        .task(id: "\(selected.rawValue)|\(shelfChoice.query(for: selected)?.key ?? "")") {
            switch selected {
            case .posts, .media, .reels:
                // The overview route's only posts fetch lived in `refresh()` as a
                // silent `try?` — a throw left the shelf on "No posts yet" with no
                // error and no retry, because the pushed route's section is
                // `.overview` and `bootstrap()` only loads posts for `.posts`.
                // The shelf now retries through `loadPostsIfNeeded`, which is a
                // no-op once the first page has landed. A chosen view
                // loads its own server page the same way.
                if let query = shelfChoice.query(for: selected) {
                    await app.profile.loadShelfPostsIfNeeded(identity, handle: profile.handle, query: query)
                }
            case .modules:
                await app.profile.loadModulesIfNeeded(
                    identity,
                    handle: profile.handle,
                    featuredIDs: profile.featuredModuleIds,
                    catalogue: app.catalogue.products, catalogueError: app.catalogue.error
                )
            case .followers:
                await app.profile.loadFollowersIfNeeded(identity, handle: profile.handle)
            case .following:
                await app.profile.loadFollowingIfNeeded(identity, handle: profile.handle)
            case .connections:
                if relationship.isManaged {
                    await app.profile.loadFollowersIfNeeded(identity, handle: profile.handle)
                    await app.profile.loadFollowingIfNeeded(identity, handle: profile.handle)
                } else {
                    await loadMutuals(profile)
                }
            case .replies, .saved, .liked, .links, .pictures:
                break
            }
        }
        // Andrei, 2026-12-16, red box round "No connections yet":
        // no outline, no background in the identity tabs. Every tab
        // empty state sits plainly on the page; loading skeletons
        // and error states here never had a card.
        .modulaPlainEmptyStates())
    }

    /// Grid ↔ list swap: crossfade + rise (opacity only under Reduce Motion).
    private var gridListTransition: AnyTransition {
        ModulaEffectGate.reduceMotion(systemReduceMotion) ? .opacity : .asymmetric(
            insertion: .opacity.combined(with: .offset(y: 10)),
            removal: .opacity
        )
    }

    private func postsShelf(_ profile: ModulaProfile, shelf: ProfileShelfTab) -> some View {
        let query = shelfChoice.query(for: shelf) ?? IdentityPostQuery(view: .all, sort: .recent)
        let collection = query.isStanding
            ? session.posts
            : (session.shelfPosts[query.key] ?? ProfileCollectionState())
        let source = query.isStanding && collection.items.isEmpty
            ? session.overviewPreviewPosts : collection.items
        let items = query.items(source)
        // A lone post is the full-width card, never a tiny grid
        // tile (IdentityPostShelfPolicy); Media and Reels keep
        // their grids.
        let grid = (shelf != .posts || postLayout.wrappedValue == .grid)
            && !(shelf == .posts
                 && IdentityPostShelfPolicy.lonePostUsesFullWidthCard(postCount: items.count))
        return VStack(alignment: .leading, spacing: 12) {
            if items.isEmpty {
                if collection.loadState == .idle || collection.loadState == .loading
                    || collection.loadState == .refreshing {
                    // Idle is a shelf that has not loaded yet, a
                    // cancelled load included: skeleton, and the
                    // load policy retries it, never an empty claim.
                    ProfilePostGridSkeleton()
                } else if collection.loadState == .unavailable {
                    // The server never confirmed this order, so no
                    // subset of recent posts stands in for it.
                    ModulaEmptyState(
                        title: "Most liked is not available yet",
                        message: "This server does not sort posts by likes yet. Recent first is real and ready.",
                        symbol: "heart"
                    )
                    .padding(.vertical, 8)
                    .accessibilityIdentifier("profile.shelf.unavailable")
                } else if case .failed = collection.loadState {
                    // A failed first page shows retry, not an empty
                    // claim under a header count that says otherwise.
                    ModulaErrorState(message: collection.lastError ?? "Unable to load posts.") {
                        Task {
                            if query.isStanding {
                                await app.profile.refreshPosts(identity, handle: profile.handle)
                            } else {
                                await app.profile.refreshShelfPosts(identity, handle: profile.handle, query: query)
                            }
                        }
                    }
                    .padding(.vertical, 8)
                } else if collection.hasMore {
                    // An older server can answer a view with an
                    // unfiltered page holding none of it. That is not
                    // an empty shelf while pages remain.
                    VStack(alignment: .leading, spacing: 10) {
                        Text("No \(query.view.tabTitle.lowercased()) in the posts loaded so far.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Button("Load more posts") {
                            Task { await app.profile.loadMoreShelfPosts(identity, handle: profile.handle, query: query) }
                        }
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: ModulaLayout.minimumTouch)
                        .accessibilityIdentifier("profile.shelf.load-more")
                    }
                    .padding(.vertical, 8)
                } else if query.view == .all {
                    emptyPosts(for: profile, compact: true)
                } else {
                    ModulaEmptyState(
                        title: shelf == .reels ? "No reels yet" : "No \(query.view.tabTitle.lowercased()) yet",
                        message: isOwnProfile
                            ? "Posts in this view will collect here."
                            : "Posts in this view from this identity will appear here.",
                        symbol: query.view.symbol
                    )
                    .padding(.vertical, 8)
                }
            } else if shelf == .posts && postLayout.wrappedValue == .circles {
                ProfileCircleMediaCanvas(
                    posts: items,
                    tint: heroTint,
                    onOpen: { post in
                        app.navigation.open(.post(post.id, .root))
                        HapticEngine.shared.play(.navigation)
                    },
                    hasMore: collection.hasMore,
                    onReachEnd: {
                        Task { await app.profile.loadMoreShelfPosts(identity, handle: profile.handle, query: query) }
                    }
                )
                .transition(gridListTransition)
            } else if grid {
                ProfilePostGrid(
                    posts: items,
                    tint: heroTint,
                    onOpen: { post in
                        app.navigation.open(.post(post.id, .root))
                        HapticEngine.shared.play(.navigation)
                    },
                    onReachEnd: {
                        Task { await app.profile.loadMoreShelfPosts(identity, handle: profile.handle, query: query) }
                    }
                )
                .transition(gridListTransition)
            } else {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(items) { post in
                        postCard(post, compactAuthor: true)
                            .onAppear {
                                if post.id == items.last?.id {
                                    Task { await app.profile.loadMoreShelfPosts(identity, handle: profile.handle, query: query) }
                                }
                            }
                    }
                }
                .transition(gridListTransition)
            }
        }
        .accessibilityIdentifier(shelf == .posts ? "profile.preview.posts" : "profile.preview.media")
    }

    private var savedShelf: some View {
        VStack(spacing: 12) {
            Image(systemName: "bookmark.fill")
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(heroTint)
                .frame(width: 64, height: 64)
                .modulaGlass(in: Circle(), interactive: false, tint: heroTint)
            Text("Only you can see what you’ve saved")
                .font(.headline)
                .multilineTextAlignment(.center)
            Text("Saved posts and your collections live in Saved.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button {
                app.navigation.open(.saved(.root))
                HapticEngine.shared.play(.navigation)
            } label: {
                Label("Open Saved", systemImage: "bookmark")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.modulaOnPrimary)
                    .padding(.horizontal, 22)
                    .frame(height: 44)
                    .contentShape(Capsule())
            }
            .buttonStyle(ModulaPressStyle(scale: 0.96, haptic: nil))
            .modulaPrimaryCTA()
            .padding(.top, 4)
            .accessibilityIdentifier("profile.saved.open")
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .accessibilityIdentifier("profile.preview.saved")
    }

    private var likedShelf: some View {
        ModulaEmptyState(
            title: "Likes aren’t public yet",
            message: "Posts this identity likes will show here once Modula supports public likes.",
            symbol: "heart"
        )
        .padding(.vertical, 8)
        .accessibilityIdentifier("profile.preview.liked")
    }

    @ViewBuilder
    private func primaryActions(_ profile: ModulaProfile) -> some View {
        if relationship.showsStrangerActions {
            ProfileToolActions(
                followTitle: profile.followState.title,
                isFollowing: profile.isFollowing,
                followBusy: followBusy,
                messageTitle: messageActionTitle,
                onPrimary: {
                    Task { await toggleFollowPrimary(profile) }
                },
                onMessage: { openMessaging(for: profile) }
            )
            .accessibilitySortPriority(90)
        }
    }

    /// Compact inline stats (X / Threads style); each count opens its list.
    private func metrics(_ profile: ModulaProfile) -> some View {
        // Accessibility text sizes: one stat per line instead of three clipped side by side.
        let layout = profileTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 16))
        let set = shelfSet
        return layout {
            // Posts, followers and following always open in place
            // when they may open at all; a built-in this identity
            // hid is a plain number to a visitor, never a door into
            // a shelf the server did not send them, and never a dead
            // button. The owner reaches their own hidden built-in
            // transiently, without it rejoining the bar.
            statLink(profile.postCount, "posts", isOpenable: set.canOpen(.posts)) { openSection(.posts) }
            statLink(profile.followerCount, profile.followerCount == 1 ? "follower" : "followers") { openSection(.followers) }
            statLink(profile.followingCount, "following") { openSection(.following) }
            // Richer stats: modules only when the profile actually ships some (real server count).
            if profile.moduleCount > 0 {
                statLink(profile.moduleCount, profile.moduleCount == 1 ? "module" : "modules",
                         isOpenable: set.canOpen(.modules)) { openSection(.modules) }
            }
            if !profileTypeSize.isAccessibilitySize { Spacer(minLength: 0) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // No rolling or counting transition: filmed 2026-12-14, the
        // counts showed 1 / 1 / 1 on their way to 18 / 1 / 13. A count
        // is the real number or it is not on screen.
        .accessibilityIdentifier("profile.stats")
    }

    private func statLink(_ value: Int, _ label: String, isOpenable: Bool = true,
                          action: @escaping () -> Void) -> some View {
        let text = HStack(spacing: 0) {
            Text(ModulaCountFormat.compact(value) ?? "0")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.primary)
            Text(" \(label)").font(.subheadline.weight(.medium)).foregroundStyle(Color.primary.opacity(0.72))
        }
        .monospacedDigit()
        .contentShape(Rectangle())
        return Group {
            if isOpenable {
                Button {
                    HapticEngine.shared.play(.selection)
                    action()
                } label: { text }
                .buttonStyle(ModulaPressStyle(scale: 0.94, haptic: nil))
            } else {
                // A hidden built-in's real number, with no door and
                // no button traits pretending there is one.
                text
            }
        }
        // Long-press: the exact number behind "1.2K", with copy.
        .contextMenu {
            let exact = value.formatted(.number)
            Text("\(exact) \(label)")
            Button("Copy Number", systemImage: "doc.on.doc") {
                UIPasteboard.general.string = exact
                HapticEngine.shared.play(.confirmation)
            }
        }
        .accessibilityLabel("\(value) \(label)")
    }

    private func availableTabs(_ profile: ModulaProfile) -> [ProfileContentTab] {
        var tabs: [ProfileContentTab] = [.posts, .modules]
        if !profile.publicLinks.isEmpty { tabs.append(.links) }
        return tabs
    }

    private func contentTabs(_ profile: ModulaProfile) -> some View {
        let tabs = availableTabs(profile)
        let selected = tabs.contains(contentTab) ? contentTab : .posts
        return VStack(alignment: .leading, spacing: 14) {
            ModulaSegmentedControl("Identity sections", selection: Binding(get: { selected }, set: { contentTab = $0 }),
                                   options: tabs, symbol: { $0.symbol }) { $0.title }
            .accessibilityIdentifier("profile.tabs")

            Group {
                switch selected {
                case .posts: postsTab(profile)
                case .modules: modulesTab(profile)
                case .links: linksTab(profile)
                }
            }
            .id(selected)
            .transition(ModulaEffectGate.reduceMotion(systemReduceMotion) ? .opacity : .asymmetric(
                insertion: .opacity.combined(with: .offset(y: 10)),
                removal: .opacity
            ))
        }
        .task(id: selected) {
            guard selected == .modules else { return }
            await app.profile.loadModulesIfNeeded(
                identity,
                handle: profile.handle,
                featuredIDs: profile.featuredModuleIds,
                catalogue: app.catalogue.products, catalogueError: app.catalogue.error
            )
        }
    }

    private func postsTab(_ profile: ModulaProfile) -> some View {
        let items = ProfilePinnedOrdering.pinnedFirst(session.posts.items.isEmpty ? session.overviewPreviewPosts : session.posts.items)
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(profile.postCount == 1 ? "1 post" : "\(ProfileCountFormatter.compact(max(profile.postCount, items.count))) posts")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if !items.isEmpty {
                    ProfilePostLayoutToggle(layout: postLayout, tint: heroTint)
                }
            }
            // The grid-size panel overlays the grid below; keep the header above it.
            .zIndex(1)
            if items.isEmpty {
                if case .loading = session.posts.loadState {
                    ProfilePostGridSkeleton()
                } else {
                    emptyPosts(for: profile, compact: true)
                }
            } else if postLayout.wrappedValue == .circles {
                ProfileCircleMediaCanvas(
                    posts: items,
                    tint: heroTint,
                    onOpen: { post in
                        app.navigation.open(.post(post.id, .root))
                        HapticEngine.shared.play(.navigation)
                    },
                    hasMore: session.posts.hasMore,
                    onReachEnd: {
                        Task { await app.profile.loadMorePosts(identity, handle: profile.handle) }
                    }
                )
                .transition(gridListTransition)
            } else if postLayout.wrappedValue == .grid,
                      !IdentityPostShelfPolicy.lonePostUsesFullWidthCard(postCount: items.count) {
                ProfilePostGrid(
                    posts: items,
                    tint: heroTint,
                    onOpen: { post in
                        app.navigation.open(.post(post.id, .root))
                        HapticEngine.shared.play(.navigation)
                    },
                    onReachEnd: {
                        Task { await app.profile.loadMorePosts(identity, handle: profile.handle) }
                    }
                )
                .transition(gridListTransition)
            } else {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(items) { post in
                        postCard(post, compactAuthor: true)
                            .onAppear {
                                if post.id == items.last?.id {
                                    Task { await app.profile.loadMorePosts(identity, handle: profile.handle) }
                                }
                            }
                    }
                }
                .transition(gridListTransition)
            }
        }
        .accessibilityIdentifier("profile.preview.posts")
    }

    private func modulesTab(_ profile: ModulaProfile) -> some View {
        let modules = session.modules.items
        return Group {
            if modules.isEmpty {
                if case .loading = session.modules.loadState {
                    ProfilePostGridSkeleton(rows: 1)
                } else if case .failed = session.modules.loadState {
                    ModulaErrorState(message: session.modules.lastError ?? "Unable to load modules.") {
                        Task {
                            // The catalogue is what failed; retrying
                            // the resolution alone could never succeed.
                            await app.catalogue.load()
                            await app.profile.loadModulesIfNeeded(
                                identity, handle: profile.handle,
                                featuredIDs: profile.featuredModuleIds,
                                catalogue: app.catalogue.products, catalogueError: app.catalogue.error)
                        }
                    }
                    .padding(.vertical, 8)
                } else {
                    emptyModules(compact: true)
                }
            } else {
                ProfileModuleGrid(
                    products: modules,
                    installedIDs: app.catalogue.installedIDs,
                    onOpen: openModule
                )
            }
        }
        .accessibilityIdentifier("profile.preview.modules")
    }

    private func linksTab(_ profile: ModulaProfile) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(profile.publicLinks) { link in
                linkRow(link)
                    .modulaScrollReveal()
            }
        }
        .accessibilityIdentifier("profile.preview.links")
    }

    private func postsPreview(_ profile: ModulaProfile) -> some View {
        let posts = Array(session.overviewPreviewPosts.prefix(3))
        return VStack(alignment: .leading, spacing: 12) {
            ProfilePreviewHeader(title: "Posts", showsSeeAll: profile.postCount > 0 || !posts.isEmpty) {
                openSection(.posts)
            }
            if posts.isEmpty {
                emptyPosts(for: profile, compact: true)
            } else {
                ForEach(posts) { post in
                    postCard(post, compactAuthor: true)
                }
            }
        }
        .accessibilityIdentifier("profile.preview.posts")
    }

    private func modulesPreview(_ profile: ModulaProfile) -> some View {
        let modules = Array(session.modules.items.prefix(4))
        return VStack(alignment: .leading, spacing: 12) {
            ProfilePreviewHeader(
                title: "Modules",
                showsSeeAll: !profile.featuredModuleIds.isEmpty || !modules.isEmpty
            ) {
                openSection(.modules)
            }
            if modules.isEmpty {
                emptyModules(compact: true)
            } else {
                ProfileModuleGrid(
                    products: modules,
                    installedIDs: app.catalogue.installedIDs,
                    onOpen: openModule
                )
            }
        }
        .accessibilityIdentifier("profile.preview.modules")
    }

    private func linksPreview(_ profile: ModulaProfile) -> some View {
        let links = Array(profile.publicLinks.prefix(3))
        return Group {
            if !links.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    ProfilePreviewHeader(title: "Links", showsSeeAll: profile.publicLinks.count > 3) {
                        openSection(.links)
                    }
                    ForEach(links) { link in
                        linkRow(link)
                    }
                }
                .accessibilityIdentifier("profile.preview.links")
            }
        }
    }

    // MARK: - Sections

    private func postsSection(_ profile: ModulaProfile, embedded: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if !embedded {
                sectionHero(profile)
            }
            LazyVStack(alignment: .leading, spacing: 0) {
                let items = session.posts.items
                switch session.posts.loadState {
                case .loading where items.isEmpty:
                    ProfilePostGridSkeleton()
                        .padding(.top, 8)
                case .failed where items.isEmpty:
                    ModulaErrorState(message: session.posts.lastError ?? "Unable to load posts.") {
                        Task { await app.profile.refreshPosts(identity, handle: profile.handle) }
                    }
                    .padding(.top, 28)
                case _ where items.isEmpty:
                    emptyPosts(for: profile, compact: false)
                        .padding(.top, 20)
                default:
                    ForEach(items) { post in
                        postCard(post, compactAuthor: true)
                            .onAppear {
                                if post.id == items.suffix(3).first?.id || post.id == items.last?.id {
                                    Task { await app.profile.loadMorePosts(identity, handle: profile.handle) }
                                }
                            }
                    }
                }
            }
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.trailing, trailingInteractionInset)
            .padding(.leading, leadingInteractionInset)
            .padding(.top, embedded ? 0 : 8)
        }
    }

    private func modulesSection(_ profile: ModulaProfile, embedded: Bool) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            if !embedded {
                sectionHero(profile)
            }
            let items = session.modules.items
            if items.isEmpty {
                emptyModules(compact: false)
                    .padding(.horizontal, ModulaLayout.contentInset)
            } else {
                ProfileModuleGrid(
                    products: items,
                    installedIDs: app.catalogue.installedIDs,
                    onOpen: openModule
                )
                .padding(.horizontal, ModulaLayout.contentInset)
            }
        }
        .padding(.top, embedded ? 0 : 8)
    }

    private enum PeopleKind { case followers, following }

    private func peopleHeading(_ title: String) -> some View {
        Text(title)
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.top, ModulaSpacing.md)
            .padding(.bottom, 2)
            .accessibilityAddTraits(.isHeader)
    }

    private func peopleRow(_ person: ModulaProfile) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ProfilePeopleRow(
                person: person,
                followBusy: followBusyIDs.contains(person.routeID),
                showsFollow: !isSameAsViewer(person),
                onOpen: { openPerson(person) },
                onFollow: { Task { await toggleFollow(person) } }
            )
            .modulaScrollReveal()
            Divider().opacity(0.3)
        }
    }

    private func peopleSection(kind: PeopleKind, profile: ModulaProfile, embedded: Bool = false) -> some View {
        let collection = kind == .followers ? session.followers : session.following
        return VStack(alignment: .leading, spacing: 0) {
            if !embedded { sectionHero(profile) }
            LazyVStack(alignment: .leading, spacing: 0) {
                switch collection.loadState {
                case .idle where collection.items.isEmpty, .loading where collection.items.isEmpty:
                    // Enhancements-50: people-shaped skeleton instead of a spinner.
                    ModulaSkeletonList(title: "Loading people", rows: 5, showsMedia: false)
                        .padding(.horizontal, embedded ? 0 : ModulaLayout.contentInset)
                case .failed where collection.items.isEmpty:
                    ModulaErrorState(message: collection.lastError ?? "Unable to load people.") {
                        Task {
                            if kind == .followers {
                                await app.profile.loadFollowersIfNeeded(identity, handle: profile.handle)
                            } else {
                                await app.profile.loadFollowingIfNeeded(identity, handle: profile.handle)
                            }
                        }
                    }
                    .padding(.top, 28)
                case _ where collection.items.isEmpty:
                    ModulaEmptyState(
                        title: kind == .followers ? "No followers yet" : "Not following anyone yet",
                        message: kind == .followers
                            ? "When people follow this identity, they’ll show up here."
                            : "Accounts this identity follows will appear here.",
                        symbol: "person.2"
                    )
                    .padding(.top, 20)
                default:
                    // Followers you know first (find 410): the server
                    // orders by your own follow edges and the headings
                    // name exactly that. No badge, count or payment
                    // moves anyone up this list. The headings render
                    // only when the server echoed that order back:
                    // an older server answers the standing list, and
                    // partitioning its loaded pages would claim a
                    // completeness the headings do not have.
                    let confirmed = kind == .followers && collection.appliedOrder == "known-first"
                    let known = confirmed ? collection.items.filter(\.isFollowing) : []
                    let rest = confirmed ? collection.items.filter { !$0.isFollowing } : collection.items
                    if !known.isEmpty {
                        peopleHeading("People you follow")
                        ForEach(known) { person in peopleRow(person) }
                        if !rest.isEmpty { peopleHeading("Everyone else") }
                    }
                    ForEach(rest) { person in peopleRow(person) }
                    peopleFooter(
                        ProfilePeopleFooter.resolve([collection]),
                        partialNote: nil,
                        loadMore: {
                            if kind == .followers {
                                await app.profile.loadMoreFollowers(identity, handle: profile.handle)
                            } else {
                                await app.profile.loadMoreFollowing(identity, handle: profile.handle)
                            }
                        },
                        refresh: {
                            if kind == .followers {
                                await app.profile.refreshFollowers(identity, handle: profile.handle)
                            } else {
                                await app.profile.refreshFollowing(identity, handle: profile.handle)
                            }
                        }
                    )
                }
            }
            .padding(.horizontal, embedded ? 0 : ModulaLayout.contentInset)
        }
    }

    /// Shared people-list footer (audit 7): a spinner only while a request is
    /// in flight, a retry when one failed, and the next page when the server
    /// says there is one. `partialNote` says out loud that the list above is
    /// not the whole list yet.
    @ViewBuilder
    private func peopleFooter(
        _ footer: ProfilePeopleFooter,
        partialNote: String?,
        loadMore: @escaping () async -> Void,
        refresh: @escaping () async -> Void
    ) -> some View {
        if footer != .none {
            VStack(alignment: .leading, spacing: 10) {
                if let partialNote {
                    Text(partialNote)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                switch footer {
                case .none:
                    EmptyView()
                case .loading:
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .accessibilityLabel("Loading more people")
                case .loadMore:
                    Button("Load more people") { Task { await loadMore() } }
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: 44)
                case .retryPage(let message):
                    Text(message).font(.footnote).foregroundStyle(.red)
                    Button("Try again") { Task { await loadMore() } }
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: 44)
                case .retryRefresh(let message):
                    Text(message).font(.footnote).foregroundStyle(.red)
                    Button("Try again") { Task { await refresh() } }
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: 44)
                }
            }
            .padding(.vertical, 16)
        }
    }

    private func linksSection(_ profile: ModulaProfile) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            sectionHero(profile)
            let links = profile.publicLinks
            if links.isEmpty {
                if isOwnProfile {
                    ContentUnavailableView {
                        Label("Add links to the places that matter.", systemImage: "link")
                    } description: {
                        Text("Links will appear on your public identity when the backend write path lands.")
                    }
                    .padding(.horizontal, ModulaLayout.contentInset)
                } else {
                    ModulaEmptyState(
                        title: "No public links.",
                        message: "This identity hasn’t shared any links.",
                        symbol: "link"
                    )
                    .padding(.horizontal, ModulaLayout.contentInset)
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(links) { link in
                        linkRow(link)
                    }
                }
                .padding(.horizontal, ModulaLayout.contentInset)
            }
        }
    }

    /// Connections are the two-way edge of the real social graph, from the same
    /// followers/following data as the Followers and Following sections: on your own
    /// profile, people who follow you and whom you follow back; on someone else's,
    /// people you follow who also follow them (the mutuals behind the header's
    /// "Followed by \u2026" line, computed by `mutualFollowers`).
    private func connectionsSection(_ profile: ModulaProfile, embedded: Bool = false) -> some View {
        let people = connectionPeople(profile)
        let sources = connectionSources
        let presentation = ProfileConnectionsPresentation.resolve(sources)
        return VStack(alignment: .leading, spacing: 0) {
            if !embedded { sectionHero(profile) }
            LazyVStack(alignment: .leading, spacing: 0) {
                if relationship.showsStrangerActions, (accountHandle ?? "").isEmpty {
                    // No signed-in identity means no "people you follow" list
                    // to intersect; that is not an empty result.
                    ModulaEmptyState(
                        title: "Sign in to see connections",
                        message: "Connections are the people you follow who also follow this identity.",
                        symbol: "person.2"
                    )
                    .padding(.top, 20)
                } else if presentation == .loading, people.isEmpty {
                    ModulaSkeletonList(title: "Loading connections", rows: 5, showsMedia: false)
                        .padding(.horizontal, embedded ? 0 : ModulaLayout.contentInset)
                } else if presentation == .failed, people.isEmpty {
                    // One source list never loaded, so the intersection is
                    // unknown — never "No connections yet".
                    ModulaErrorState(message: sources.compactMap(\.lastError).first ?? "Unable to load connections.") {
                        Task { await refreshConnectionSources(profile) }
                    }
                    .padding(.top, 28)
                } else {
                    if people.isEmpty, presentation == .complete {
                        ModulaEmptyState(
                            title: "No connections yet",
                            message: relationship.isManaged
                                ? "When someone this identity follows follows it back, they’ll show up here."
                                : "People you follow who also follow this identity will show up here.",
                            symbol: "person.2"
                        )
                        .padding(.top, 20)
                    } else if people.isEmpty {
                        Text("No connections in the people loaded so far.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .padding(.top, 20)
                    } else {
                        ForEach(people) { person in
                            ProfilePeopleRow(
                                person: person,
                                followBusy: followBusyIDs.contains(person.routeID),
                                showsFollow: !isSameAsViewer(person),
                                onOpen: { openPerson(person) },
                                onFollow: {
                                    Task { await toggleFollow(person) }
                                }
                            )
                            .modulaScrollReveal()
                            Divider().opacity(0.3)
                        }
                    }
                    if presentation == .partial || presentation == .failed {
                        peopleFooter(
                            ProfilePeopleFooter.resolve(sources),
                            partialNote: "This list is not complete yet — more people may still be loaded.",
                            loadMore: { await loadMoreConnectionSources(profile) },
                            refresh: { await refreshConnectionSources(profile) }
                        )
                    }
                }
            }
            .padding(.horizontal, embedded ? 0 : ModulaLayout.contentInset)
        }
    }

    /// The two lists Connections intersects: your followers and following on
    /// your own identity; their followers and the people you follow on theirs.
    private var connectionSources: [ProfileCollectionState<ModulaProfile>] {
        if relationship.isManaged { return [session.followers, session.following] }
        return [session.followers, app.profile.session(for: .me, handleHint: accountHandle).following]
    }

    private func refreshConnectionSources(_ profile: ModulaProfile) async {
        await app.profile.refreshFollowers(identity, handle: profile.handle)
        if relationship.isManaged {
            await app.profile.refreshFollowing(identity, handle: profile.handle)
        } else if let accountHandle {
            await app.profile.refreshFollowing(.me, handle: accountHandle)
        }
    }

    private func loadMoreConnectionSources(_ profile: ModulaProfile) async {
        // Each call no-ops when its list has no later page.
        await app.profile.loadMoreFollowers(identity, handle: profile.handle)
        if relationship.isManaged {
            await app.profile.loadMoreFollowing(identity, handle: profile.handle)
        } else if let accountHandle {
            await app.profile.loadMoreFollowing(.me, handle: accountHandle)
        }
    }

    private func connectionPeople(_ profile: ModulaProfile) -> [ModulaProfile] {
        if relationship.isManaged {
            let followed = Set(session.following.items.map { $0.handle.lowercased() })
            guard !followed.isEmpty else { return [] }
            // Only the identity itself is filtered out: the main account
            // can be a real connection of a company identity.
            return session.followers.items.filter {
                followed.contains($0.handle.lowercased())
                    && $0.handle.caseInsensitiveCompare(profile.handle) != .orderedSame
            }
        }
        return mutualFollowers(profile)
    }

    private func sectionHero(_ profile: ModulaProfile) -> some View {
        Group {
            if presentation(profile).isPersonal {
                personalSectionHero(profile)
            } else {
                // Followers and posts under the identity's own header,
                // never a person's cover, Focus or monetisation row.
                IdentityKindHeader(
                    presentation: presentation(profile),
                    name: profile.displayName,
                    handle: profile.handle,
                    bio: profile.bio,
                    verifiedOrganisation: profile.page?.verifiedOrganisation ?? false,
                    imageURL: profile.avatarURL,
                    coverURL: profile.coverURL,
                    badges: profile.badges,
                    topInset: ProfileFullBleedMetrics.windowSafeAreaTop,
                    leadingInset: leadingInteractionInset,
                    trailingInset: trailingInteractionInset)
                    .padding(.bottom, 14)
            }
        }
    }

    private func personalSectionHero(_ profile: ModulaProfile) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            heroMedia(profile)
            VStack(alignment: .leading, spacing: 16) {
                ProfileIdentityBlock(profile: profile, showsFollowsYou: relationship.showsStrangerActions, part: .details)
                ProfileActionsRow(
                    profile: profile,
                    selected: section,
                    showsModules: true,
                    onPosts: { openSection(.posts) },
                    onFollowers: { openSection(.followers) },
                    onFollowing: { openSection(.following) },
                    onModules: { openSection(.modules) }
                )
                heroActions(profile)
                monetisationSupportRow(profile)
            }
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.top, 10)
            .padding(.leading, leadingInteractionInset)
            .padding(.trailing, trailingInteractionInset)
            .padding(.bottom, 12)
        }
    }

    // MARK: - Rows / cards

    private func postCard(_ post: SocialPost, compactAuthor: Bool) -> some View {
        let resolved = app.posts.resolved(post)
        return PostCard(
            post: resolved,
            showsCompactAuthor: compactAuthor,
            showsActionRail: post.hasMedia,
            // The standing itself, not a Bool: a managed post keeps
            // no stranger row, and only the primary is offered an
            // edit the editor accepts.
            ownership: PostOwnership(relationship),
            onOpenPost: {
                app.navigation.open(.post(resolved.id, .root))
                HapticEngine.shared.play(.navigation)
            },
            onOpenAuthor: {
                // Same-person on profile; still no-op safely if tapped.
            },
            onLike: {
                Task {
                    app.postActions.ingest(resolved)
                    await app.postActions.toggleLike(resolved)
                    app.home.syncVisibleEngagement()
                }
            },
            onComment: {
                app.navigation.open(.post(resolved.id, .comments))
                HapticEngine.shared.play(.navigation)
            },
            onRepost: {
                Task {
                    app.postActions.ingest(resolved)
                    await app.postActions.toggleRepost(resolved)
                    app.home.syncVisibleEngagement()
                }
            },
            onSave: {
                Task {
                    app.postActions.ingest(resolved)
                    await app.postActions.toggleSave(resolved)
                    app.home.syncVisibleEngagement()
                }
            },
            onShare: {
                // The shared sheet, checked; never the system sheet with
                // an unchecked post address.
                PostSharing.share(resolved, app: app)
            },
            onContextAction: { handlePostContextAction($0, post: resolved) },
            onOpenMedia: { _ in
                app.navigation.open(.post(resolved.id, .root))
            },
            onOpenModule: { module in
                app.navigation.push(.productHub(.module(module.id, .overview)))
                HapticEngine.shared.play(.navigation)
            },
            style: .immersive
        )
        .modifier(PostSwipeActions(
            enabled: resolved.media.count <= 1,
            warpTreatment: PostSwipeWarpPolicy.treatment(for: resolved),
            saved: resolved.saved,
            accent: app.appearance.liveAccent,
            onSave: {
                Task {
                    app.postActions.ingest(resolved)
                    await app.postActions.toggleSave(resolved)
                    app.home.syncVisibleEngagement()
                }
                app.navigation.flash(resolved.saved ? "Removed from Bookmarks" : "Saved to Bookmarks", symbol: resolved.saved ? "bookmark.slash" : "bookmark.fill")
            },
            onShare: {
                PostSharing.share(resolved, app: app)
            }
        ))
        .padding(.horizontal, -ModulaLayout.contentInset)
        .padding(.leading, -leadingInteractionInset)
        .padding(.trailing, -trailingInteractionInset)
        .padding(.horizontal, ModulaLayout.postBleedGutter)
        .accessibilityIdentifier("profile.post.\(resolved.id)")
    }

    private func linkRow(_ link: ProfileLink) -> some View {
        Button {
            if let url = link.url {
                ProfileAboutGrid.openSafely(url, openURL: openURL)
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "link")
                    .foregroundStyle(.primary)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(link.label)
                        .font(.body.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if let domain = link.domain ?? link.url?.host {
                        Text(domain)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(link.url == nil)
        .accessibilityLabel(link.label)
        .accessibilityIdentifier("profile.link.\(link.id)")
    }

    /// No posts, in the identity's own words. A company has not
    /// posted yet; it has no story starting here, and only the voice
    /// currently acting as it can post from this spot.
    @ViewBuilder
    private func emptyPosts(for profile: ModulaProfile, compact: Bool) -> some View {
        if presentation(profile).isPersonal {
            personalEmptyPosts(isOwn: relationship.isCurrentVoice, compact: compact)
        } else if relationship == .acting {
            ContentUnavailableView {
                Label("\(profile.displayName) hasn't posted yet.", systemImage: "text.bubble")
            } description: {
                Text("You're acting as this identity, so its first post can be yours.")
            } actions: {
                Button {
                    app.navigation.open(.compose(.post))
                    HapticEngine.shared.play(.navigation)
                } label: {
                    Text("Create Post")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, GeneratedDesignContract.Spacing.lg)
                        .frame(minHeight: GeneratedDesignContract.Layout.minimumTouchTarget)
                        .contentShape(Capsule())
                }
                .buttonStyle(ModulaPressStyle(scale: 0.96, haptic: nil))
                .modulaPrimaryCTA()
                .accessibilityIdentifier("profile.empty.compose")
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, compact ? 8 : 20)
        } else {
            ModulaEmptyState(
                title: "\(profile.displayName) hasn't posted yet.",
                message: standing == .visitor
                    ? "When it shares something public, it will show up here."
                    : "Act as \(profile.displayName) to post as this identity.",
                symbol: "text.bubble"
            )
            .padding(.vertical, compact ? 4 : 12)
        }
    }

    @ViewBuilder
    private func personalEmptyPosts(isOwn: Bool, compact: Bool) -> some View {
        if isOwn {
            ContentUnavailableView {
                Label("Your story starts here.", systemImage: "text.bubble")
            } description: {
                Text("Share your first post.")
            } actions: {
                Button {
                    app.navigation.open(.compose(.post))
                    HapticEngine.shared.play(.navigation)
                } label: {
                    Text("Create Post")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, GeneratedDesignContract.Spacing.lg)
                        .frame(minHeight: GeneratedDesignContract.Layout.minimumTouchTarget)
                        .contentShape(Capsule())
                }
                .buttonStyle(ModulaPressStyle(scale: 0.96, haptic: nil))
                .modulaPrimaryCTA()
                .accessibilityIdentifier("profile.empty.compose")
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, compact ? 8 : 20)
        } else {
            ModulaEmptyState(
                title: "No posts yet.",
                message: "This identity hasn’t shared anything public.",
                symbol: "text.bubble"
            )
            .padding(.vertical, compact ? 4 : 12)
        }
    }

    private func emptyModules(compact: Bool) -> some View {
        Group {
            if isOwnProfile {
                ContentUnavailableView {
                    Label("Make your identity modular.", systemImage: "shippingbox")
                } description: {
                    Text("Feature the modules that represent what you use, build or share.")
                } actions: {
                    Button {
                        app.navigation.open(.productHub(.featured))
                        HapticEngine.shared.play(.navigation)
                    } label: {
                        Text("Choose Modules")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, GeneratedDesignContract.Spacing.lg)
                            .frame(minHeight: GeneratedDesignContract.Layout.minimumTouchTarget)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(ModulaPressStyle(scale: 0.96, haptic: nil))
                    .modulaPrimaryCTA()
                    .accessibilityIdentifier("profile.empty.modules.choose")
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, compact ? 4 : 12)
            } else {
                ModulaEmptyState(
                    title: "No public modules yet.",
                    message: "This identity hasn’t featured any modules.",
                    symbol: "shippingbox"
                )
                .padding(.vertical, compact ? 4 : 12)
            }
        }
    }

    // MARK: - Actions

    private var taskKey: String {
        "\(identity.description):\(section.rawValue):\(accountHandle ?? "")"
    }

    private func bootstrap() async {
        // Load the profile and the module catalogue concurrently: the profile used to
        // wait for the whole catalogue before its first request (slow first paint).
        let catalogueLoad = Task { await app.catalogue.load() }
        // The standing facts (owned identities, pages) beside the
        // profile, so an owned identity opened from a comment is
        // recognised as managed rather than offered stranger actions.
        let ownershipLoad = Task {
            guard app.auth.isSignedIn else { return }
            await app.identities.loadIfNeeded()
            await app.actingActor.loadPagesIfNeeded()
        }
        await app.profile.loadIfNeeded(
            identity,
            handleHint: userID,
            accountHandle: accountHandle,
            catalogue: app.catalogue.products, catalogueError: app.catalogue.error
        )
        await catalogueLoad.value
        if let resolved = app.profile.session(for: identity, handleHint: accountHandle).profile,
           !resolved.featuredModuleIds.isEmpty {
            await app.profile.loadModulesIfNeeded(
                identity,
                handle: resolved.handle,
                featuredIDs: resolved.featuredModuleIds,
                catalogue: app.catalogue.products, catalogueError: app.catalogue.error
            )
        }
        await ownershipLoad.value
        // Only the loaded identity's own handle, ever: falling back to
        // the main account's handle here loaded the main account's
        // posts and people into another identity's session when its
        // profile failed. A failed profile keeps its honest error and
        // retry, and nothing else loads.
        guard let handle = app.profile.session(for: identity, handleHint: accountHandle).profile?.handle
        else { return }

        let featured = app.profile.session(for: identity, handleHint: accountHandle).profile?.featuredModuleIds ?? []
        switch section {
        case .posts, .textPosts, .media, .photos, .videos:
            await app.profile.loadPostsIfNeeded(identity, handle: handle)
        case .modules:
            await app.profile.loadModulesIfNeeded(
                identity,
                handle: handle,
                featuredIDs: featured,
                catalogue: app.catalogue.products, catalogueError: app.catalogue.error
            )
        case .followers:
            await app.profile.loadFollowersIfNeeded(identity, handle: handle)
        case .following:
            await app.profile.loadFollowingIfNeeded(identity, handle: handle)
        case .connections:
            if relationship.isManaged {
                await app.profile.loadFollowersIfNeeded(identity, handle: handle)
                await app.profile.loadFollowingIfNeeded(identity, handle: handle)
            } else if let profile {
                await loadMutuals(profile)
            }
        case .overview, .links, .edit:
            break
        }
    }

    private func refreshCurrent() async {
        // refresh() already fetched and applied the first posts page above, so
        // fetching it again here was the same GET twice, back-to-back.
        let postsFresh = await app.profile.refresh(
            identity,
            handleHint: userID,
            accountHandle: accountHandle,
            catalogue: app.catalogue.products, catalogueError: app.catalogue.error
        )
        // The loaded identity's own handle only (see bootstrap).
        guard let profile else { return }
        let handle = profile.handle
        // Refresh the shelf actually on show, not the route this
        // screen happened to be opened with.
        switch selectedShelf(profile) {
        case .posts, .media, .reels:
            if let query = shelfChoice.query(for: selectedShelf(profile)), !query.isStanding {
                await app.profile.refreshShelfPosts(identity, handle: handle, query: query)
            } else if !postsFresh {
                await app.profile.refreshPosts(identity, handle: handle)
            }
        case .modules:
            await app.catalogue.load()
            await app.profile.loadModulesIfNeeded(
                identity,
                handle: handle,
                featuredIDs: profile.featuredModuleIds,
                catalogue: app.catalogue.products, catalogueError: app.catalogue.error
            )
        case .followers:
            await app.profile.refreshFollowers(identity, handle: handle)
        case .following:
            await app.profile.refreshFollowing(identity, handle: handle)
        case .connections:
            if relationship.isManaged {
                await app.profile.refreshFollowers(identity, handle: handle)
                await app.profile.refreshFollowing(identity, handle: handle)
            } else {
                await app.profile.refreshFollowers(identity, handle: handle)
                await loadMutuals(profile)
            }
        case .pictures:
            await identityMediaStore.load(
                profileID: profile.id, client: app.client, force: true)
        case .replies, .saved, .liked, .links:
            break
        }
    }

    private func openSection(_ next: ProfileSection) {
        // Edit is its own task and still pushes. Everything else is a
        // shelf of this identity: select it here, under the same
        // header and the same close button, and bring it into view.
        if next != .edit, let target = ProfileIdentityFlow.shelf(for: next) {
            // A shelf that may not open -- a visitor's hidden
            // built-in, a kind surface's zero following, modules that do
            // not exist -- is no door at all; its count was already
            // plain text, so nothing here can be a dead tap.
            guard shelfSet.canOpen(target) else { return }
            selectedCustomTab = nil
            shelfChosenByUser = true
            transientShelf = shelfSet.bar.contains(target) ? nil : target
            withAnimation(ModulaEffectGate.reduceMotion(systemReduceMotion) ? nil : .spring(response: 0.34, dampingFraction: 0.82)) {
                shelf = target
            }
            shelfScrollAnimated = true
            shelfScrollRequest += 1
            HapticEngine.shared.play(.selection)
            return
        }
        if identity == .me || isOwnProfile {
            app.navigation.push(.me(next))
        } else if let routeID = profile?.routeID ?? userID {
            app.navigation.push(.profile(routeID, next))
        }
        HapticEngine.shared.play(.navigation)
    }

    private func openModule(_ moduleId: String) {
        app.navigation.push(.productHub(.module(moduleId, .overview)))
        HapticEngine.shared.play(.navigation)
    }

    private func openPerson(_ person: ModulaProfile) {
        app.navigation.push(.profile(person.routeID, .overview))
        HapticEngine.shared.play(.navigation)
    }

    private func isSameAsViewer(_ person: ModulaProfile) -> Bool {
        relationship(to: person).isManaged
    }

    private func toggleFollow(_ person: ModulaProfile) async {
        guard !isSameAsViewer(person), !followBusyIDs.contains(person.routeID) else { return }
        followBusyIDs.insert(person.routeID)
        defer { followBusyIDs.remove(person.routeID) }
        HapticEngine.shared.play(.selection)
        app.profile.seed(person)
        let personIdentity = ProfileIdentity.handle(person.handle)
        if person.isFollowing {
            await app.profile.unfollow(identity: personIdentity, handleHint: person.handle)
        } else {
            await app.profile.follow(
                identity: personIdentity,
                handleHint: person.handle,
                signedIn: app.auth.isSignedIn
            )
            app.actingActor.celebrateEngagement(.follow)
        }
    }

    private func toggleFollowPrimary(_ profile: ModulaProfile) async {
        guard relationship.showsStrangerActions else { return }
        followBusy = true
        HapticEngine.shared.play(.lightImpact)
        defer { followBusy = false }
        if profile.isFollowing {
            await app.profile.unfollow(identity: identity, handleHint: profile.handle)
        } else {
            await app.profile.follow(
                identity: identity,
                handleHint: profile.handle,
                signedIn: app.auth.isSignedIn
            )
            if app.actingActor.celebrateEngagement(.follow) {
                HapticEngine.shared.play(.followComplete)
            }
        }
    }

    private func openAvatarViewer(_ profile: ModulaProfile) {
        guard profile.avatarURL != nil else { return }
        mediaViewer = IdentityPictureViewerContext(
            profile: profile, kind: .avatar, standing: pictureStanding)
    }

    private func openCoverViewer(_ profile: ModulaProfile) {
        guard profile.coverURL != nil else { return }
        mediaViewer = IdentityPictureViewerContext(
            profile: profile, kind: .cover, standing: pictureStanding)
    }

    private func presentShare(_ profile: ModulaProfile) {
        showsShareSheet = true
        HapticEngine.shared.play(.lightImpact)
    }

    private func copyProfileLink(_ profile: ModulaProfile) {
        UIPasteboard.general.string = profile.shareURL.absoluteString
        withAnimation { copiedBanner = true }
        HapticEngine.shared.play(.confirmation)
        Task {
            try? await Task.sleep(for: .seconds(1.4))
            await MainActor.run {
                withAnimation { copiedBanner = false }
            }
        }
    }


    private var messageActionTitle: String? {
        if app.messaging.capabilities.send { return "Message" }
        if app.inMail.capabilities.send { return "Send In-Mail" }
        return nil
    }

    /// Message opens the 1:1 chat with this person (existing thread, else a starter addressed to them),
    /// never the inbox. Without chat, In-Mail compose opens already addressed to them.
    private func openMessaging(for profile: ModulaProfile) {
        // Personal strangers only, the same fence as the panel door:
        // messaging a secondary actor is unproven in production.
        guard relationship.showsStrangerActions, presentation(profile).isPersonal else { return }
        let person = profile.handle.isEmpty ? profile.id : profile.handle
        if app.messaging.capabilities.send {
            if let existing = app.messaging.directConversation(with: person) {
                app.navigation.push(.messages(.conversation(existing.id)))
            } else {
                app.navigation.push(.messages(.direct(person)))
            }
            HapticEngine.shared.play(.navigation)
            return
        }
        if app.inMail.capabilities.send {
            if !profile.handle.isEmpty { app.inMail.draft.toHandle = profile.handle }
            app.navigation.push(.messages(.inMail(.compose)))
            HapticEngine.shared.play(.navigation)
        }
    }

    /// Only a real, live story rings the avatar — never the composer "+" placeholder.
    private func storyRing(for profile: ModulaProfile) -> StoryRingState? {
        guard let group = app.stories.groups.first(where: { $0.author.id == profile.id || $0.author.handle == profile.handle }),
              group.hasStories, !group.isComposerPlaceholder else { return nil }
        return group.ring
    }

    private func openProfileStory(_ profile: ModulaProfile) {
        guard let group = app.stories.groups.first(where: { $0.author.id == profile.id || $0.author.handle == profile.handle }),
              group.hasStories, !group.isComposerPlaceholder else {
            openAvatarViewer(profile)
            return
        }
        // Rail entries are summaries (no items), so resolve through the store, which hydrates.
        Task {
            guard let route = await app.stories.destination(for: group) else {
                openAvatarViewer(profile)
                return
            }
            app.navigation.push(route)
            HapticEngine.shared.play(.navigation)
        }
    }

    // MARK: - Identity panel

    private func openIdentityMenu(_ mode: IdentityMenuMode) {
        identityMenuInitialMode = mode
        showsIdentityMenu = true
        HapticEngine.shared.play(.contextOpen)
        if relationship.showsStrangerActions, app.auth.isSignedIn {
            Task { await app.profile.loadMuteStateIfNeeded() }
        }
    }

    private func closeIdentityMenu() {
        showsIdentityMenu = false
        identityMenuInitialMode = .menu
    }

    private func identityMenuLayout(_ profile: ModulaProfile) -> ProfileMoreMenuLayout {
        var capabilities = ProfileContextActions.Capabilities()
        if !app.auth.isSignedIn {
            capabilities.canMute = false
            capabilities.canBlock = false
            capabilities.canReport = false
        }
        let shelfKeys: [(String, ProfileShelfTab)] = [
            ("posts", .posts), ("media", .media), ("modules", .modules),
            ("followers", .followers), ("following", .following),
            ("connections", .connections), ("links", .links),
        ]
        let options = ProfileContextActions.IdentityOptions(
            muteState: app.profile.muteState(profileID: profile.id),
            muteBusy: app.profile.isMuteBusy(profileID: profile.id),
            isFollowing: profile.isFollowing,
            canFollow: app.auth.isSignedIn && relationship.showsStrangerActions,
            messageTitle: ProfileContextActions.identityMessageTitle(
                relationship: relationship,
                presentation: presentation(profile),
                availableTitle: messageActionTitle),
            shelves: shelfKeys.filter { shelfSet.canOpen($0.1) }.map(\.0),
            hasPhoto: profile.avatarURL != nil,
            hasCover: profile.coverURL != nil,
            canCopyHandle: !profile.handle.isEmpty,
            canShowCode: relationship.showsStrangerActions,
            canShowInsights: relationship == .primary && app.auth.isSignedIn,
            canShowDashboard: relationship == .primary && app.auth.isSignedIn)
        return ProfileMoreMenuLayout(
            actions: ProfileContextActions.moreMenu(
                relationship: relationship,
                canManageIdentity: ownedIdentityRecord != nil,
                canActAs: managedActorID != nil,
                capabilities: capabilities,
                options: options),
            isOwn: relationship.isManaged)
    }

    private func identityStandingLine(_ profile: ModulaProfile) -> String {
        let resolved = presentation(profile)
        var parts = [resolved.kindLabel]
        if let verification = resolved.standingVerificationTitle(
            pageBlock: profile.page, isVerified: profile.isVerified) {
            parts.append(verification)
        }
        switch relationship {
        case .primary, .owned: parts.append("Your identity")
        case .acting: parts.append("Acting as \(profile.displayName)")
        case .pageRole: parts.append("You help manage this page")
        case .other:
            if profile.isFollowing { parts.append("Following") }
            if profile.followsViewer { parts.append("Follows you") }
            if app.profile.muteState(profileID: profile.id).isMuted { parts.append("Muted") }
        }
        return parts.joined(separator: " · ")
    }

    private func identityMenuSubtitle(_ action: ModulaContextAction, profile: ModulaProfile) -> String? {
        switch action.id {
        case "mute":
            switch app.profile.muteState(profileID: profile.id) {
            case .muted: return "Muted — their posts stay out of your feeds"
            case .loading: return "Checking your mutes…"
            case .failed: return "Your mute list could not be loaded"
            case .unconfirmed: return "Hide their posts from your feeds. They are not notified."
            case .unmuted: return "Hide their posts from your feeds. They are not notified."
            }
        case "mute-retry": return "Your mute list could not be loaded. Nothing was guessed."
        case "follow-toggle":
            return profile.isFollowing ? "Stop seeing their new posts in Following"
                                       : "See their new posts in Following"
        case "message": return "Open your conversation with this identity"
        case "about-identity": return "Joined, verification, affiliations and handle record"
        case "share": return "Send this identity to someone"
        case "copy-link": return profile.shareURL.absoluteString
        case "copy-handle": return "@\(profile.handle)"
        case "modula-code": return "A code anyone can scan to open this identity"
        case "shelf-posts": return profile.postCount == 1 ? "1 post" : "\(profile.postCount) posts"
        case "shelf-media": return "Photos and videos from their posts"
        case "shelf-modules": return "Modules this identity features"
        case "shelf-followers": return profile.followerCount == 1 ? "1 follower" : "\(profile.followerCount) followers"
        case "shelf-following": return "\(profile.followingCount) identities"
        case "shelf-connections": return "People you have in common"
        case "shelf-links": return "Links this identity chose to publish"
        case "view-photo": return "See the identity picture full screen"
        case "view-cover": return "See the cover full screen"
        case "edit": return "Name, picture, cover, bio and links"
        case "insights": return "Engagement and followers from real activity"
        case "dashboard": return "Subscriptions, tips and gifts"
        case "saved": return "Posts you kept"
        case "drafts": return "Posts you started"
        case "profiles": return "Your assembled modula arrangements: tabs, Board and settings"
        case "identities": return "Every identity on this account"
        case "manage-identity": return "Page fields, team, people and ownership"
        case "act-as": return "Post and comment as \(profile.displayName)"
        case "act-as-yourself": return "Go back to your primary identity"
        case "preview-visitor": return "See what a visitor sees"
        case "settings": return "Account and identity settings"
        case "block": return "Remove the follow both ways and make this identity unavailable"
        case "report": return "Send this identity to reviewers with a reason"
        default: return nil
        }
    }

    private func handleIdentityMenuAction(_ action: ModulaContextAction, profile: ModulaProfile) {
        // Mute and Follow stay in the panel so the row itself proves
        // the new state; every door that goes somewhere closes it.
        if !["mute", "mute-retry", "follow-toggle"].contains(action.id) {
            closeIdentityMenu()
        }
        handleContextAction(action, profile: profile)
    }

    private func toggleMute(_ profile: ModulaProfile) {
        guard relationship.showsStrangerActions, app.auth.isSignedIn else { return }
        let state = app.profile.muteState(profileID: profile.id)
        guard let requested = state.requestedMuted else {
            Task { await app.profile.loadMuteStateIfNeeded(force: true) }
            return
        }
        Task {
            let done = await app.profile.setMuted(requested, profileID: profile.id)
            if done {
                app.navigation.flash(
                    requested ? "Muted @\(profile.handle). Their posts stay out of your feeds."
                              : "Unmuted @\(profile.handle)",
                    symbol: requested ? "speaker.slash.fill" : "speaker.wave.2.fill",
                    actionTitle: "Undo") {
                        Task { _ = await app.profile.setMuted(!requested, profileID: profile.id) }
                    }
            } else {
                app.navigation.flash(
                    requested ? "Could not mute @\(profile.handle). Nothing was changed."
                              : "Could not unmute @\(profile.handle). Nothing was changed.",
                    symbol: "exclamationmark.triangle.fill",
                    actionTitle: "Retry") {
                        toggleMute(profile)
                    }
            }
        }
    }

    private func handleContextAction(_ action: ModulaContextAction, profile: ModulaProfile) {
        switch action.id {
        case "share":
            presentShare(profile)
        case "copy-link":
            copyProfileLink(profile)
        case "saved":
            app.navigation.open(.saved(.root))
            HapticEngine.shared.play(.navigation)
        case "drafts":
            app.navigation.open(.drafts(.root))
            HapticEngine.shared.play(.navigation)
        case "about-identity":
            showsIdentityAbout = true
            HapticEngine.shared.play(.navigation)
        case "modula-code":
            showsModulaCode = true
        case "preview-visitor":
            app.profile.setVisitorPreview(true)
            HapticEngine.shared.play(.navigation)
        case "settings":
            app.navigation.open(.settings(.account(.root)))
            HapticEngine.shared.play(.navigation)
        case "profiles":
            showsProfiles = true
            HapticEngine.shared.play(.navigation)
        case "identities":
            showsIdentities = true
            HapticEngine.shared.play(.navigation)
        case "edit":
            openSection(.edit)
        case "frames":
            showsFrames = true
            HapticEngine.shared.play(.selection)
        case "manage-identity":
            managedIdentity = ownedIdentityRecord
            HapticEngine.shared.play(.navigation)
        case "act-as":
            if let actorID = managedActorID {
                Task { await app.actingActor.setActingActor(actorId: actorID, handle: profile.handle) }
            }
            HapticEngine.shared.play(.selection)
        case "act-as-yourself":
            app.actingActor.setActingAsPrimary()
            HapticEngine.shared.play(.selection)
        case "mute":
            toggleMute(profile)
        case "mute-retry":
            Task { await app.profile.loadMuteStateIfNeeded(force: true) }
        case "follow-toggle":
            Task { await toggleFollowPrimary(profile) }
        case "message":
            openMessaging(for: profile)
        case "copy-handle":
            UIPasteboard.general.string = "@\(profile.handle)"
            HapticEngine.shared.play(.confirmation)
            app.navigation.flash("Handle copied", symbol: "at")
        case "insights":
            app.navigation.open(.settings(.creator(.insights)))
            HapticEngine.shared.play(.navigation)
        case "dashboard":
            app.navigation.open(.settings(.monetisation(.dashboard)))
            HapticEngine.shared.play(.navigation)
        case let id where id.hasPrefix("shelf-"):
            switch String(id.dropFirst("shelf-".count)) {
            case "posts": openSection(.posts)
            case "media": openSection(.media)
            case "modules": openSection(.modules)
            case "followers": openSection(.followers)
            case "following": openSection(.following)
            case "connections": openSection(.connections)
            case "links": openSection(.links)
            default: break
            }
        case "block":
            guard relationship.showsStrangerActions else { return }
            openIdentityMenu(.block)
        case "report":
            guard relationship.showsStrangerActions else { return }
            openIdentityMenu(.report)
        case "view-photo":
            openAvatarViewer(profile)
        case "view-cover":
            openCoverViewer(profile)
        case "change-photo":
            mediaAction = .pick(.avatar)
        case "edit-photo":
            mediaAction = .cropExisting(.avatar)
        case "remove-photo":
            mediaAction = .remove(.avatar)
        case "change-cover":
            mediaAction = .pick(.cover)
        case "reposition-cover":
            mediaAction = .cropExisting(.cover)
        case "remove-cover":
            mediaAction = .remove(.cover)
        default:
            break
        }
    }

    private func handlePostContextAction(_ action: ModulaContextAction, post: SocialPost) {
        HapticEngine.shared.play(.contextOpen)
        switch action.id {
        case "save":
            Task {
                app.postActions.ingest(post)
                await app.postActions.toggleSave(post)
                app.home.syncVisibleEngagement()
            }
        case "save-collection":
            app.navigation.presented = .collectionPicker(postID: post.id)
        case "copy-link":
            PostSharing.copyLink(post, app: app)
        case "share":
            app.navigation.presented = .universalShare(.post(
                id: post.id,
                authorName: post.author?.displayName,
                excerpt: post.text,
                hasMedia: !post.media.isEmpty
            ))
        case "hide":
            app.postActions.hideLocally(post)
        case "mute-author":
            Task {
                await app.profile.mute(identity: identity, handleHint: profile?.handle)
            }
        case "report", "spam":
            // The post, not the identity: this used to open "Report
            // this identity?" for a post row and drop "spam". The
            // identity's own menu still owns that dialog.
            PostMenuExecutor.reportAction(action.id, post: post, ownership: PostOwnership(relationship), app: app)
        case "edit-post":
            app.navigation.open(.post(post.id, .edit))
        case "delete":
            Task {
                _ = await app.postActions.deletePost(post)
            }
        default:
            break
        }
    }

}


/// Sticky profile shelf tabs. Posts / Media / Modules are real data; Saved (own) opens
/// the Saved library. Replies and Likes need API support that doesn't exist yet.
enum ProfileShelfTab: String, Hashable, Identifiable {
    case posts, replies, media, reels, modules, followers, following, connections, links, saved, liked
    /// Picture/cover history (server #558). Never in the canonical
    /// fallback and never from the built-in alone: only where the
    /// server supplied it and its history loaded.
    case pictures

    var id: String { rawValue }

    /// Capability-gated: Replies and Likes were always-empty placeholder tabs (profile posts
    /// carry no parent field and likes aren't public). They come back when the API says so.
    static func visible(isOwnProfile: Bool, repliesAvailable: Bool = false, publicLikesAvailable: Bool = false) -> [ProfileShelfTab] {
        var tabs: [ProfileShelfTab] = [.posts]
        if repliesAvailable { tabs.append(.replies) }
        tabs += [.media, .reels, .modules]
        if publicLikesAvailable { tabs.append(.liked) }
        if isOwnProfile { tabs.append(.saved) }
        return tabs
    }

    var title: String {
        switch self {
        case .posts: "Posts"
        case .replies: "Replies"
        case .media: "Media"
        case .reels: "Reels"
        case .modules: "Modules"
        case .followers: "Followers"
        case .following: "Following"
        case .connections: "Connections"
        case .links: "Links"
        case .saved: "Saved"
        case .liked: "Likes"
        case .pictures: "Pictures"
        }
    }

    var symbol: String {
        switch self {
        case .posts: "square.grid.2x2"
        case .replies: "arrowshape.turn.up.left"
        case .media: "photo.on.rectangle"
        case .reels: "play.rectangle"
        case .modules: "shippingbox"
        case .followers: "person.2"
        case .following: "person.crop.circle.badge.checkmark"
        case .connections: "point.3.connected.trianglepath.dotted"
        case .links: "link"
        case .saved: "bookmark"
        case .liked: "heart"
        case .pictures: "photo.on.rectangle.angled"
        }
    }

    /// Grid / list toggle applies to post-based shelves.
    var usesLayout: Bool { self == .posts || self == .media }
}

/// One continuous identity (Andrei, 2026-12-14: "when I press on
/// posts, followers, following... it takes me to other screens...
/// make it a flow"). Pure policy so the shelf set, the route mapping
/// and the landing are testable without a screen.
///
/// The server tab set is the contract (`ProfileContentTabs`): hidden
/// tabs never arrive for non-owners, and nothing invents tabs for
/// another identity. So the bar is the identity's chosen content
/// shelves exactly, plus the people shelves no built-in governs --
/// never a hidden built-in forced back in, and never an empty
/// Modules shelf for an identity with no modules. A count that
/// points at a shelf which may not open is plain text; the owner
/// reaches their own hidden built-in transiently, in place, without
/// it rejoining the bar. No write path fills a non-person
/// identity's following today, so its Following shelf stands only
/// when the server really counts some; it has no
/// identity-to-products read and no personal links or connections.
struct ProfileShelfSet: Equatable {
    let bar: [ProfileShelfTab]
    let isPersonal: Bool
    /// The primary seeing themselves, never visitor preview.
    let isOwner: Bool
    let hasRealModules: Bool

    /// Whether a count, a see-all or a route may open this shelf in
    /// place. The bar always may. Off the bar, only the owner's own
    /// hidden Posts, and their hidden Modules when real modules
    /// exist -- a visitor is never handed a shelf the server did
    /// not send them, and Saved is never transient.
    func canOpen(_ shelf: ProfileShelfTab) -> Bool {
        if bar.contains(shelf) { return true }
        guard isPersonal, isOwner else { return false }
        switch shelf {
        case .posts: return true
        case .modules: return hasRealModules
        default: return false
        }
    }
}

/// The scroll view's real container and content insets. RootView
/// reserves the floating chrome as a bottom scroll margin in a tab
/// and the panel reserves nothing, so the rect `scrollTo` aligns
/// in is measured, never assumed from the window.
struct ProfileShelfViewport: Equatable {
    var containerHeight: CGFloat = 0
    var contentInsetTop: CGFloat = 0
    var contentInsetBottom: CGFloat = 0
}

/// Where the shelf anchor lands. The anchor is the zero-height line
/// just above the shelf bar, and it lands at the pin line: the safe
/// area plus the 44 pt navigation bar. On a person the in-scroll
/// bar and the floating copy then coincide exactly, as the pin swap
/// was built to do, and the first row stands the bar's whole
/// measured height plus the content padding below that line -- fully
/// under the floating shelf, whatever the text sizes made it.
/// On an organisation, team or page there is no pinned copy, so the
/// bar itself stands below the navigation header instead of under
/// it. No top scroll content margin is set for this: the cover still
/// bleeds to the physical top edge and the pull still changes no
/// inset. A shelf too short to scroll that far is clamped by the
/// scroll view to as high as its content allows, still in view.
struct ProfileShelfLanding: Equatable {
    var safeAreaTop: CGFloat
    var navigationBarHeight: CGFloat = 44
    var shelfBarHeight: CGFloat
    var contentTopPadding: CGFloat = 8

    var anchorY: CGFloat { safeAreaTop + navigationBarHeight }
    var floatingBarBottom: CGFloat { anchorY + shelfBarHeight }
    var firstContentY: CGFloat { floatingBarBottom + contentTopPadding }

    /// `scrollTo` aligns the anchor point of the zero-height line
    /// with the same fraction of the inset scroll rect, so the
    /// fraction is the pin line measured inside that rect.
    func unitPoint(viewport: ProfileShelfViewport) -> UnitPoint {
        let effective = viewport.containerHeight
            - viewport.contentInsetTop - viewport.contentInsetBottom
        guard effective > 0 else { return .top }
        let y = (anchorY - viewport.contentInsetTop) / effective
        return UnitPoint(x: 0.5, y: min(max(y, 0), 1))
    }
}

enum ProfileIdentityFlow {
    static let shelfAnchorID = "profile.identity.shelf"

    static func shelfSet(content: [ProfileShelfTab], isPersonal: Bool, hasLinks: Bool,
                         isOwner: Bool, hasRealModules: Bool,
                         followingCount: Int = 0) -> ProfileShelfSet {
        var bar: [ProfileShelfTab] = []
        for tab in content where !bar.contains(tab) { bar.append(tab) }
        // Defence behind the derivation: Saved is the primary's
        // library, and an identity with no real modules shows no
        // empty Modules shelf to anyone but its owner, whose chosen
        // bar stands as they chose it.
        if !isOwner { bar.removeAll { $0 == .saved } }
        if !isOwner, !hasRealModules { bar.removeAll { $0 == .modules } }
        // A secondary's following is structurally zero until a write
        // path exists: a zero is not dressed as a shelf, and a real
        // count is never hidden if one ever arrives.
        if !isPersonal, followingCount <= 0 { bar.removeAll { $0 == .following } }
        let people: [ProfileShelfTab] = isPersonal
            ? [.followers, .following, .connections] + (hasLinks ? [.links] : [])
            : [.followers] + (followingCount > 0 ? [.following] : [])
        for tab in people where !bar.contains(tab) {
            if let privateIndex = bar.firstIndex(where: { $0 == .saved || $0 == .liked }) {
                bar.insert(tab, at: privateIndex)
            } else {
                bar.append(tab)
            }
        }
        return ProfileShelfSet(bar: bar, isPersonal: isPersonal,
                               isOwner: isOwner, hasRealModules: hasRealModules)
    }

    /// The shelf a route section selects in place. Overview selects
    /// nothing (the identity's own opening shelf stands) and Edit is
    /// a separate task, never a shelf.
    static func shelf(for section: ProfileSection) -> ProfileShelfTab? {
        switch section {
        case .posts, .textPosts: .posts
        case .media, .photos, .videos: .media
        case .modules: .modules
        case .followers: .followers
        case .following: .following
        case .connections: .connections
        case .links: .links
        case .overview, .edit: nil
        }
    }

    /// The routed opening's landing, or nothing: no profile, the
    /// store's unavailable state, a not-found, and a shelf that may
    /// not open all keep the state the screen already shows. This
    /// policy does not read profile visibility.
    static func initialLanding(section: ProfileSection, set: ProfileShelfSet,
                               loadState: ProfileLoadState,
                               hasProfile: Bool) -> ProfileShelfTab? {
        guard hasProfile else { return nil }
        switch loadState {
        case .unavailable, .notFound: return nil
        case .idle, .loading, .refreshing, .loaded, .failed: break
        }
        guard let target = shelf(for: section), set.canOpen(target) else { return nil }
        return target
    }
}



/// The identity page's own background: the canvas everywhere, except
/// the identity panel's root, where it paints nothing so the shared
/// panel frost shows between the cover and the cards. The scroll
/// content background is hidden in both, and the soft scroll edge is
/// asked for in both, so clear is a colour decision, never a second
/// scroll configuration.
private struct ProfileRootBackgroundModifier: ViewModifier {
    let clear: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if clear {
            content
                .scrollContentBackground(.hidden)
                .modulaSoftScrollEdge()
        } else {
            content.modulaCanvas()
        }
    }
}

/// The system top scroll-edge blur also covered the pinned tabs (they sit right under the
/// bar); Profile draws its own strip behind the bar + tabs instead.
private struct ProfileTopEdgeEffectHidden: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.scrollEdgeEffectHidden(true, for: .top)
        } else {
            content
        }
    }
}


/// The identity menu's layout: plain groups in the order a person
/// reaches for them, the shelves behind one Explore row, and safety
/// always last on its own. An action no group names still stands
/// rather than vanishing, and nothing appears twice.
struct ProfileMoreMenuLayout {
    let groups: [[ModulaContextAction]]
    /// The identity's shelves, its picture and cover, and the handle
    /// -- one step inside the panel, never a second menu's worth of
    /// rows down the first one.
    let explore: [ModulaContextAction]
    /// Mute, Block, Report: a stranger's alone, always the end.
    let safety: [ModulaContextAction]

    var allActions: [ModulaContextAction] {
        groups.flatMap { $0 } + explore + safety
    }

    init(actions: [ModulaContextAction], isOwn: Bool) {
        func pick(_ ids: [String]) -> [ModulaContextAction] {
            ids.compactMap { id in actions.first { $0.id == id } }
        }
        let exploreIDs = ["shelf-posts", "shelf-media", "shelf-modules", "shelf-followers",
                          "shelf-following", "shelf-connections", "shelf-links",
                          "view-photo", "view-cover", "copy-handle"]
        let safetyIDs = isOwn ? [] : ["mute", "mute-retry", "block", "report"]
        let groupIDs: [[String]] = isOwn
            ? [["edit", "manage-identity", "act-as", "act-as-yourself",
                "insights", "dashboard", "settings"],
               ["saved", "drafts", "profiles", "identities"],
               ["share", "copy-link", "modula-code", "preview-visitor", "about-identity"]]
            : [["message", "follow-toggle"],
               ["share", "copy-link", "modula-code", "about-identity"]]
        explore = pick(exploreIDs)
        safety = pick(safetyIDs)
        var kept = groupIDs.map(pick).filter { !$0.isEmpty }
        let named = Set(groupIDs.flatMap { $0 } + exploreIDs + safetyIDs)
        let leftovers = actions.filter { !named.contains($0.id) }
        if !leftovers.isEmpty {
            // With the ordinary groups, never after safety.
            kept.append(leftovers)
        }
        groups = kept
    }

    /// Menu words, not settings words: the identity is already in
    /// the header, so its rows do not repeat it. The full title
    /// stays the row's VoiceOver label.
    static func shortTitle(_ action: ModulaContextAction) -> String {
        switch action.id {
        case "share": "Share"
        case "copy-link": "Copy link"
        default: action.title
        }
    }
}

/// Pinned posts as a compact horizontal rail on the profile overview (tap opens the post).
struct ProfilePinnedRail: View {
    let posts: [SocialPost]
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Pinned", systemImage: "pin.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(posts) { post in
                        Button {
                            app.postActions.ingest(post)
                            app.navigation.open(.post(post.id, .root))
                            HapticEngine.shared.play(.navigation)
                        } label: { card(post) }
                        .buttonStyle(ModulaPressStyle(scale: 0.96, haptic: nil))
                        .accessibilityLabel("Pinned post: \(post.text.map(ModulaRichText.plainText) ?? "media")")
                    }
                }
            }
            .modulaHorizontalRail()
            .scrollClipDisabled()
        }
        .accessibilityIdentifier("profile.pinned")
    }

    private func card(_ post: SocialPost) -> some View {
        let image = post.media.first.map { ModulaPostMapper.attachment($0) }.flatMap { $0.kind == .image ? $0 : nil }
        return VStack(alignment: .leading, spacing: 6) {
            if let image {
                ModulaRemoteImage(url: image.bestPreviewURL ?? image.playableURL,
                                  cacheKey: "attachment:\(image.id):feed-image",
                                  maximumPixelSize: ModulaFeedImage.maxPixels) { phase in
                    switch phase {
                    case .success(let ui): Image(uiImage: ui).resizable().scaledToFill()
                    default: Color.primary.opacity(0.08)
                    }
                }
                .frame(width: 176, height: 96)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            Text(post.text?.isEmpty == false ? post.text! : "Photo or video")
                .font(.footnote.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(image == nil ? 5 : 2)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(width: 196, height: image == nil ? 120 : 170, alignment: .topLeading)
        .modulaGlass(in: RoundedRectangle(cornerRadius: 18, style: .continuous), interactive: true)
    }
}
