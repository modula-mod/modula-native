import SwiftUI

/// Community detail redesign — Modula Builders.
///
/// Implements mockups 5 and 8 (the same screen, two selected tabs):
/// - Mockup 5: Feed tab — pinned welcome post, member posts, next event,
///   membership pill with a menu.
/// - Mockup 8: Overview tab — featured discussion, members rail, upcoming
///   event with RSVP, resources.
///
/// Data comes only from `CommunityStore` (`app.communities`). There are no
/// hardcoded member counts, like/comment/share counts, "going" counts,
/// hashtags, or member names in this file: counts render from
/// `CommunitySummary` / `CommunityEvent`, post engagement renders through
/// `SharedFeedPostCard`, and every person shown is a real
/// `CommunityMember` from the server.
///
/// Deliberate deviations from the mockups (see notes-detail.md):
/// - No verified badge on the community name: `CommunitySummary` has no
///   verification field. (`SocialAuthor.isVerified` exists, but only for
///   post authors, and `SharedFeedPostCard` already renders it.)
/// - No trending-hashtags rail: there is no trending-topics endpoint in
///   `CommunityAPI`.
/// - No Invite cell in the members rail and no attendee avatar stack on
///   the event card: there is no community share URL in `ModulaShareLink`
///   and no attendee list on `CommunityEvent`.
/// - The mockup's "Getting Started" / "Component Library" resource cards
///   have no backing endpoint, so Resources points at real destinations
///   instead (About, Community settings).
/// - The mockup's red Joined pill is rendered with the unified secondary
///   glass pill; accent-filled action buttons are banned by
///   `scripts/verify-boundaries.py`, so Join uses `.buttonStyle(.modulaPrimary)`.
///
/// Wiring: point the `.modulaBuilders` case in `CommunityRootView` at
/// `CommunityDetailRedesignView()` to replace `CommunityBuildersView`.
/// This file is additive — it does not edit `CommunityModels.swift`,
/// `CommunityHubViews.swift`, or `CommunityDetailViews.swift` — and
/// `CommunityBuildersTab` is left untouched for the legacy view.
enum CommunityDetailTab: String, CaseIterable, Hashable, Identifiable, Sendable {
    case overview, feed, events, members, about

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: "Overview"
        case .feed: "Feed"
        case .events: "Events"
        case .members: "Members"
        case .about: "About"
        }
    }

    var symbol: String {
        switch self {
        case .overview: "house"
        case .feed: "text.bubble"
        case .events: "calendar"
        case .members: "person.2"
        case .about: "info.circle"
        }
    }
}

struct CommunityDetailRedesignView: View {
    @Environment(AppEnvironment.self) private var app
    @State private var tab: CommunityDetailTab = .overview
    @State private var confirmLeave = false
    @State private var showsCreatePost = false
    @State private var eventDetail: CommunityEvent?

    private var accent: Color { app.appearance.liveAccent }
    private var community: CommunityDetails? { app.communities.selectedCommunity }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: ModulaSpacing.md) {
                if app.communities.contentState.isLoading && community == nil {
                    ProgressView("Loading community…")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 48)
                } else if let community {
                    hero(community)
                    identityRow(community)
                    if let message = app.communities.contentState.message {
                        CommunityStateBanner(message: message, symbol: "wifi.slash")
                    }
                    if let message = app.communities.actionError {
                        CommunityStateBanner(message: message, symbol: "exclamationmark.triangle")
                    }
                    tabs
                    tabBody(community)
                } else {
                    ModulaEmptyState(
                        title: "Community unavailable",
                        message: app.communities.contentState.message ?? "This community could not be found.",
                        symbol: "person.3"
                    )
                }
            }
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.bottom, 28)
        }
        .modulaSoftScrollEdge()
        .modulaRefreshable { await app.communities.refreshSelected(signedIn: app.auth.isSignedIn) }
        .task { await app.communities.loadBuildersIfNeeded(signedIn: app.auth.isSignedIn) }
        .toolbar { detailToolbar }
        .confirmationDialog("Leave \(community?.summary.name ?? CommunityCopy.buildersTitle)?", isPresented: $confirmLeave, titleVisibility: .visible) {
            Button("Leave community", role: .destructive) {
                Task {
                    await app.communities.leave()
                    HapticEngine.shared.play(app.communities.actionError == nil ? .success : .failure)
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(item: $eventDetail) { event in
            Group {
                // Shared-sheet step 5.
                ModulaSheet(sizing: .form) {
                    NavigationStack {
                        CommunityEventDetailView(event: event)
                    }
                }
            }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $showsCreatePost) {
            Group {
                // Shared-sheet step 5.
                ModulaSheet(sizing: .form) {
                    CommunityCreatePostSheet()
                }
            }
            .modulaSheetStyle()
        }
        .accessibilityIdentifier("community.detail.screen")
    }

    // MARK: - Hero + identity

    private func hero(_ community: CommunityDetails) -> some View {
        ZStack(alignment: .bottomLeading) {
            coverArtwork(community)
                .frame(height: 200).frame(maxWidth: .infinity).clipped()
                .accessibilityHidden(true)
            LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .center, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 6) {
                Text(community.summary.category.uppercased())
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 10).frame(height: 24)
                    .modulaGlass(in: Capsule(), interactive: false)
                Text(community.summary.description.isEmpty ? community.summary.name : community.summary.description)
                    .font(.title3.bold())
                    .lineLimit(3)
            }
            .foregroundStyle(.white)
            .padding(18)
        }
        .frame(height: 200)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(.white.opacity(0.25), lineWidth: 0.8))
        .shadow(color: .black.opacity(0.15), radius: 14, y: 6)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func coverArtwork(_ community: CommunityDetails) -> some View {
        if let url = community.summary.artwork.coverURL {
            ModulaRemoteImage(url: url, cacheKey: "community-cover:\(url.path)", maximumPixelSize: 1200) { phase in
                switch phase {
                case .success(let image):
                    Image(uiImage: image).resizable().scaledToFill()
                case .loading, .failure:
                    Image("SceneStudio").resizable().scaledToFill()
                }
            }
        } else {
            Image("SceneStudio").resizable().scaledToFill()
        }
    }

    private func identityRow(_ community: CommunityDetails) -> some View {
        HStack(spacing: ModulaSpacing.sm) {
            CommunityMark()
            VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
                Text(community.summary.name)
                    .font(.title3.bold())
                    .lineLimit(1)
                Text("\(community.summary.memberCount) members · \(visibilityLabel(community.summary.visibility))")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            membershipControl(community)
        }
    }

    private func visibilityLabel(_ visibility: CommunityVisibility) -> String {
        switch visibility {
        case .public: "Public community"
        case .private: "Private community"
        }
    }

    /// The mockup's Joined pill. Join is the unified primary button; the
    /// Joined state is a neutral glass pill opening a menu, because leaving
    /// is a secondary action that asks first (members lose posting/voting).
    @ViewBuilder
    private func membershipControl(_ community: CommunityDetails) -> some View {
        switch community.summary.membership {
        case .active:
            Menu {
                if app.auth.isSignedIn {
                    Button {
                        app.navigation.push(.community(.settings))
                        HapticEngine.shared.play(.navigation)
                    } label: {
                        Label("Community settings", systemImage: "gearshape")
                    }
                }
                Button(role: .destructive) {
                    confirmLeave = true
                } label: {
                    Label("Leave community", systemImage: "person.crop.circle.badge.minus")
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark").font(.subheadline.weight(.bold))
                    Text("Joined").font(.subheadline.weight(.semibold))
                    Image(systemName: "chevron.down").font(.caption.weight(.semibold))
                }
                .padding(.horizontal, ModulaSpacing.sm)
                .frame(minHeight: 44)
            }
            .buttonStyle(.plain)
            .modulaGlass(in: Capsule(), interactive: true, specular: true)
            .disabled(app.communities.actionInProgress)
            .accessibilityIdentifier("community.detail.membership")
            .accessibilityHint("Double-tap to leave this community")
        case .pending:
            Text("Request pending")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, ModulaSpacing.sm)
                .frame(minHeight: 44)
                .modulaGlass(in: Capsule(), interactive: false, specular: true)
        case .banned:
            Text("Unavailable")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, ModulaSpacing.sm)
                .frame(minHeight: 44)
                .modulaGlass(in: Capsule(), interactive: false, specular: true)
        case .none:
            Button {
                Task {
                    await app.communities.join(signedIn: app.auth.isSignedIn)
                    HapticEngine.shared.play(app.communities.actionError == nil ? .success : .failure)
                }
            } label: {
                Text("Join community")
            }
            .buttonStyle(.modulaPrimary)
            .disabled(app.communities.actionInProgress)
            .accessibilityIdentifier("community.detail.join")
        }
    }

    // MARK: - Tabs

    private var tabs: some View {
        ModulaSegmentedControl(
            "Community",
            selection: $tab,
            options: CommunityDetailTab.allCases,
            symbol: { $0.symbol },
            identifier: { "community.detail.tab.\($0.rawValue)" }
        ) { $0.title }
    }

    @ViewBuilder
    private func tabBody(_ community: CommunityDetails) -> some View {
        switch tab {
        case .overview:
            overviewBody
        case .feed:
            feedBody
        case .events:
            eventsBody
        case .members:
            membersBody
        case .about:
            aboutBody(community)
        }
    }

    // MARK: - Overview (mockup 8)

    private var overviewBody: some View {
        VStack(alignment: .leading, spacing: 20) {
            if let featured = featuredPost {
                VStack(alignment: .leading, spacing: 10) {
                    sectionHeader(title: "Featured discussion") { tab = .feed }
                    pinnedPostCard(featured)
                }
            }
            if !app.communities.members.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    sectionHeader(title: "Members") { tab = .members }
                    membersRail
                }
            }
            if let event = nextEvent {
                VStack(alignment: .leading, spacing: 10) {
                    sectionHeader(title: "Upcoming event") { tab = .events }
                    upcomingEventCard(event)
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                Text("Resources")
                    .font(.title3.bold())
                    .padding(.horizontal, ModulaSpacing.hairline)
                resourcesPanel
            }
        }
    }

    private func sectionHeader(title: String, seeAll: @escaping () -> Void) -> some View {
        ModulaSectionHeader(title: title, action: seeAll,
                            actionIdentifier: "community.detail.see-all.\(title.lowercased().replacingOccurrences(of: " ", with: "-"))")
            .padding(.horizontal, ModulaSpacing.hairline)
    }

    /// The server-featured post, if the server featured one. When nothing is
    /// featured the section is omitted rather than promoting an arbitrary post.
    private var featuredPost: CommunityPost? {
        app.communities.posts.first(where: { $0.featuredAt != nil })
    }

    private func pinnedPostCard(_ item: CommunityPost) -> some View {
        // Featured here is community state (featuredAt); the frameless row
        // prints its own Pinned line for an author-profile pin. Show this
        // label only when the row will not, so Pinned never appears twice.
        // The cached post is the one SharedFeedPostCard renders.
        let rowShowsPinned = (app.posts.post(id: item.post.id) ?? item.post).isPinned
        return VStack(alignment: .leading, spacing: 10) {
            if !rowShowsPinned {
                Label("Pinned", systemImage: "pin.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(accent)
                    .accessibilityLabel("Pinned post")
            }
            SharedFeedPostCard(post: item.post, identifierPrefix: "community")
        }
    }

    private var membersRail: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 14) {
                ForEach(app.communities.members) { member in
                    Button {
                        app.navigation.push(.profile(member.profile.routeID, .overview))
                        HapticEngine.shared.play(.navigation)
                    } label: {
                        VStack(spacing: 6) {
                            ModulaAvatar(
                                initials: member.profile.initials,
                                url: member.profile.avatarURL,
                                size: 56,
                                name: member.profile.displayName
                            )
                            Text(member.profile.displayName)
                                .font(.caption.weight(.medium))
                                .lineLimit(1)
                                .frame(width: 64)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("community.detail.member.\(member.actorID)")
                }
            }
            .padding(.horizontal, ModulaSpacing.hairline)
        }
    }

    /// The next scheduled event that has not ended yet.
    private var nextEvent: CommunityEvent? {
        app.communities.events
            .filter { $0.status == "scheduled" && $0.endsAt > Date() }
            .sorted { $0.startsAt < $1.startsAt }
            .first
    }

    private func upcomingEventCard(_ event: CommunityEvent) -> some View {
        CommunityPanel {
            VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                HStack(alignment: .top, spacing: ModulaSpacing.sm) {
                    VStack(spacing: ModulaSpacing.hairline) {
                        Text(event.startsAt.formatted(.dateTime.day()))
                            .font(.title2.bold())
                        Text(event.startsAt.formatted(.dateTime.month(.abbreviated)).uppercased())
                            .font(.caption2.weight(.semibold))
                    }
                    .frame(width: 64, height: 64)
                    .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous), interactive: false, specular: true)
                    VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
                        Text(event.title).font(.title3.bold())
                        Text(event.startsAt.formatted(date: .abbreviated, time: .shortened))
                            .font(.subheadline).foregroundStyle(.secondary)
                        Text(event.location.name ?? locationLabel(event.location.type))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                HStack(spacing: 10) {
                    rsvpButton(event)
                    Label(event.capacitySummary ?? "\(event.goingCount) going", systemImage: "person.2")
                        .font(.caption).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Button {
                        eventDetail = event
                        HapticEngine.shared.play(.navigation)
                    } label: {
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .frame(width: 44, height: 44)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Open event details")
                }
            }
        }
    }

    private func rsvpButton(_ event: CommunityEvent) -> some View {
        let going = event.viewerResponse == .going
        return Button {
            Task {
                await app.communities.respond(eventID: event.id, response: going ? nil : .going)
                HapticEngine.shared.play(app.communities.actionError == nil ? .success : .failure)
            }
        } label: {
            Label(going ? "Going" : "RSVP", systemImage: going ? "checkmark" : "calendar.badge.plus")
        }
        .buttonStyle(.modulaPrimary)
        .disabled(
            event.status != "scheduled" || app.communities.actionInProgress
                || !app.communities.capabilities.canVoteAndRSVP
                || event.goingBlockedByCapacity
        )
        .accessibilityHint(event.goingBlockedByCapacity ? "This event is full." : "")
        .accessibilityIdentifier("community.detail.event.rsvp.\(event.id)")
    }

    private func locationLabel(_ type: String) -> String {
        switch type {
        case "online": "Online"
        case "inPerson": "In person"
        default: "To be announced"
        }
    }

    /// The mockup's resource cards have no backing endpoint, so these point
    /// at real destinations: the About tab and the Community settings route.
    private var resourcesPanel: some View {
        VStack(spacing: 0) {
            Button {
                tab = .about
                HapticEngine.shared.play(.selection)
            } label: {
                ModulaInfoRow(
                    symbol: "doc.text",
                    tint: accent,
                    title: "Getting started",
                    subtitle: "What this community is for, and how posting works."
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("community.detail.resource.about")
            Divider().padding(.leading, 64)
            Button {
                app.navigation.push(.community(.settings))
                HapticEngine.shared.play(.navigation)
            } label: {
                ModulaInfoRow(
                    symbol: "gearshape",
                    tint: accent,
                    title: "Community settings",
                    subtitle: "Membership, posting and notifications."
                )
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("community.detail.resource.settings")
        }
        .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.panel, style: .continuous), interactive: false, specular: true)
    }

    // MARK: - Feed (mockup 5)

    private var feedBody: some View {
        // Batch I: orderedFeedPosts scans for a featured post and
        // filters the feed when one exists. This VStack is not lazy,
        // and every row read its last id, so that ran once per post.
        let orderedFeedPosts = self.orderedFeedPosts
        return VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            createPostButton
            if app.communities.posts.isEmpty {
                CommunityPanel { Text(CommunityCopy.postsEmpty).font(.subheadline).foregroundStyle(.secondary) }
            } else {
                ForEach(orderedFeedPosts) { item in
                    if item.featuredAt != nil {
                        pinnedPostCard(item)
                    } else {
                        SharedFeedPostCard(post: item.post, identifierPrefix: "community")
                    }
                    if item.id == orderedFeedPosts.last?.id, app.communities.postsNextCursor != nil {
                        ProgressView().task { await app.communities.loadMorePosts() }
                    }
                }
            }
        }
    }

    /// Server-featured posts first, in server order otherwise.
    private var orderedFeedPosts: [CommunityPost] {
        let posts = app.communities.posts
        guard let featured = posts.first(where: { $0.featuredAt != nil }) else { return posts }
        return [featured] + posts.filter { $0.id != featured.id }
    }

    /// Opens the create-post sheet (collages 3–4). The sheet owns the text
    /// field, the "Soon" attachment rows and the Join path for non-members,
    /// so the feed keeps no inline composer and no duplicate `createPost`
    /// call site. Always shown — the sheet explains itself when posting is
    /// unavailable instead of the feed hiding the entry point.
    private var createPostButton: some View {
        CommunityPanel {
            Button {
                showsCreatePost = true
                HapticEngine.shared.play(.navigation)
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "square.and.pencil")
                        .foregroundStyle(.secondary)
                    Text("Create a post")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("community.post.create")
        }
    }

    // MARK: - Events / Members / About

    private var eventsBody: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            if app.communities.events.isEmpty {
                CommunityPanel { Text(CommunityCopy.eventsEmpty).font(.subheadline).foregroundStyle(.secondary) }
            } else {
                ForEach(app.communities.events) { event in
                    CommunityEventCard(event: event) {
                        eventDetail = event
                        HapticEngine.shared.play(.navigation)
                    }
                    if event.id == app.communities.events.last?.id, app.communities.eventsNextCursor != nil {
                        ProgressView().task { await app.communities.loadMoreEvents() }
                    }
                }
            }
        }
    }

    private var membersBody: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            if app.communities.members.isEmpty {
                CommunityPanel { Text(CommunityCopy.membersEmpty).font(.subheadline).foregroundStyle(.secondary) }
            } else {
                ForEach(app.communities.members) { member in
                    Button {
                        app.navigation.push(.profile(member.profile.routeID, .overview))
                        HapticEngine.shared.play(.navigation)
                    } label: {
                        CommunityPanel {
                            HStack(spacing: ModulaSpacing.sm) {
                                ModulaAvatar(initials: member.profile.initials, url: member.profile.avatarURL, size: 44, name: member.profile.displayName)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(member.profile.displayName).font(.headline)
                                    Text("@\(member.profile.handle) · \(member.role.rawValue.capitalized)")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("community.detail.member.\(member.actorID)")
                    if member.id == app.communities.members.last?.id, app.communities.membersNextCursor != nil {
                        ProgressView().task { await app.communities.loadMoreMembers() }
                    }
                }
            }
        }
    }

    private func aboutBody(_ community: CommunityDetails) -> some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.md) {
            CommunityPanel {
                VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                    Text(community.summary.name).font(.headline)
                    Text(community.summary.description.isEmpty ? "No description has been added." : community.summary.description)
                        .font(.subheadline).foregroundStyle(.secondary)
                    Label(community.postingPolicy == .members ? "Members can post" : "Moderators can post", systemImage: "text.bubble")
                        .font(.caption.weight(.semibold))
                }
            }
            VStack(spacing: 0) {
                ModulaInfoRow(
                    symbol: community.summary.visibility == .private ? "lock.fill" : "globe",
                    tint: accent,
                    title: visibilityLabel(community.summary.visibility),
                    subtitle: community.membershipPolicy == .approval ? "Membership requires approval" : "Open membership"
                )
                Divider().padding(.leading, 64)
                ModulaInfoRow(
                    symbol: "person.3",
                    tint: accent,
                    title: "\(community.summary.memberCount) members",
                    subtitle: memberSubtitle(community.summary.membership)
                )
                Divider().padding(.leading, 64)
                ModulaInfoRow(
                    symbol: "calendar",
                    tint: accent,
                    title: "\(app.communities.events.count) events",
                    subtitle: "Server-persisted community schedule"
                )
                if let role = community.summary.viewerRole {
                    Divider().padding(.leading, 64)
                    ModulaInfoRow(
                        symbol: "person.crop.circle",
                        tint: accent,
                        title: "Your role: \(role.rawValue.capitalized)",
                        subtitle: community.summary.membership == .active ? "You are a member" : memberSubtitle(community.summary.membership)
                    )
                }
                if let createdAt = community.createdAt {
                    Divider().padding(.leading, 64)
                    ModulaInfoRow(
                        symbol: "clock",
                        tint: accent,
                        title: "Created \(createdAt.formatted(date: .abbreviated, time: .omitted))",
                        subtitle: "Community details come from GreenField"
                    )
                }
            }
            .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.panel, style: .continuous), interactive: false, specular: true)
        }
    }

    private func memberSubtitle(_ membership: CommunityMembership) -> String {
        switch membership {
        case .active: "You are a member"
        case .pending: "Your request is pending"
        case .banned: "Membership unavailable"
        case .none: "Join to post, vote and RSVP"
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var detailToolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            ModulaHeaderActionGroup {
                Button { app.navigation.push(.community(.poll)) } label: { Image(systemName: "chart.bar") }
                    .accessibilityLabel("Community polls")
                if app.auth.isSignedIn {
                    Button { app.navigation.push(.community(.settings)) } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("Community Settings")
                }
            }
        }
    }
}
