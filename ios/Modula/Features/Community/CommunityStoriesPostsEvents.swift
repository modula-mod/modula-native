import SwiftUI

// MARK: - Community stories, posts & events (mockups 3, 4, 6, 7, 9)
//
// What this file adds, and what it deliberately does NOT rebuild:
// - Stories feed (mockup 7) and a Create Story entry (mockup 6): new, built on
//   `app.stories` (`StoryTray`, `StoryCoverCard`, `StoryCenteredCarousel`) and
//   the real composer (`StoryCreateView`, reached via `.stories(.create)`).
// - Community post detail: a thin community-context wrapper. The full post
//   detail — comments thread, likes, reactions, shares, edit — already exists
//   as `PostDetailView` and is already reachable from every community post
//   card (`SharedFeedPostCard` pushes `.post(id, section)`); this file does
//   not duplicate it.
// - Create post sheet: a sheet around the real `CommunityStore.createPost`.
// - Single-event detail (mockup 9): new. The event *list* already exists as
//   `CommunityEventView`; this is the detail screen for one event.
//
// Rules: real data only (stores + backend capabilities), accent is always
// `liveAccent`, segmented rows use `ModulaSegmentedControl`, primary actions
// use `.modulaPrimaryCTA()`. Nothing here hardcodes a mockup number, name
// or date. See `notes-stories-posts-events.md` for wiring + honest gaps.

// MARK: - Stories feed (mockup 7)

enum CommunityStoriesFeedTab: String, CaseIterable, Identifiable {
    case stories, reels, live
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var symbol: String {
        switch self {
        case .stories: "circle.dashed"
        case .reels: "play.square"
        case .live: "dot.radiowaves.left.and.right"
        }
    }
}

/// Stories feed for Community: Stories / Reels / Live tabs, the stories row,
/// a featured story, Explore, Following, and create-story entry points.
/// Only the Stories tab has live data today — Reels and Live have no backend
/// behind them, so they show honest empty states instead of fake content.
struct CommunityStoriesFeedView: View {
    @Environment(AppEnvironment.self) private var app
    @State private var tab: CommunityStoriesFeedTab = .stories

    private var accent: Color { app.appearance.liveAccent }
    private var groups: [StoryGroup] { app.stories.trayGroups }
    private var others: [StoryGroup] { groups.filter { !$0.isOwn && $0.hasStories } }
    private var unseen: [StoryGroup] { others.filter { $0.ring == .unseen } }
    /// The big card: the first unseen story, else the most recent one.
    private var featured: StoryGroup? { unseen.first ?? others.first }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                ModulaSegmentedControl("Stories", selection: $tab, options: CommunityStoriesFeedTab.allCases,
                                       symbol: { $0.symbol },
                                       identifier: { "community.stories.tab.\($0.rawValue)" }) { $0.title }
                switch tab {
                case .stories: storiesTab
                case .reels:
                    ModulaEmptyState(title: "Reels aren't here yet",
                                     message: "Short video reels are coming to Community.",
                                     symbol: "play.square")
                        .padding(.top, ModulaSpacing.lg)
                case .live:
                    ModulaEmptyState(title: "Live isn't here yet",
                                     message: "Live stories are coming to Community.",
                                     symbol: "dot.radiowaves.left.and.right")
                        .padding(.top, ModulaSpacing.lg)
                }
            }
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.bottom, 40)
        }
        .modulaCanvas()
        .modulaSoftScrollEdge()
        .refreshable { await app.stories.refresh() }
        .navigationTitle("Stories")
        .navigationBarTitleDisplayMode(.inline)
        .task { await app.stories.loadIfNeeded() }
        .accessibilityIdentifier("community.stories.feed")
    }

    @ViewBuilder
    private var storiesTab: some View {
        if let message = app.stories.actionError {
            CommunityStateBanner(message: message, symbol: "exclamationmark.triangle")
        }
        StoryTray(groups: groups, onSelect: open, onCreate: create)
        if groups.isEmpty {
            ModulaEmptyState(title: "No stories yet",
                             message: "Stories disappear after 24 hours. Share one to get things going.",
                             symbol: "circle.dashed")
            Button(action: create) {
                Label("Create story", systemImage: "plus")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, ModulaLayout.contentInset)
                    .frame(minHeight: 44)
            }
            .buttonStyle(.modulaPress)
            .modulaPrimaryCTA()
            .frame(maxWidth: .infinity)
        } else {
            if let featured {
                section("Featured") {
                    StoryCoverCard(group: featured, accent: accent, width: 280) { open(featured) }
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            if !unseen.isEmpty {
                section("New for you", count: unseen.count) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: ModulaSpacing.sm) {
                            ForEach(unseen) { group in
                                StoryCoverCard(group: group, accent: accent, width: 132) { open(group) }
                            }
                        }
                        .padding(.horizontal, ModulaLayout.contentInset)
                    }
                    .modulaHorizontalRail()
                    .padding(.horizontal, -ModulaLayout.contentInset)
                }
            }
            if !others.isEmpty {
                section("Following", count: others.count) {
                    LazyVGrid(columns: ModulaGrid.columns(2, spacing: ModulaSpacing.gutter), spacing: ModulaSpacing.gutter) {
                        ForEach(others) { group in
                            StoryCoverCard(group: group, accent: accent, width: nil) { open(group) }
                        }
                    }
                }
            }
            createOptions
        }
    }

    private var createOptions: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            Text("Create story").font(.headline)
            HStack(spacing: 10) {
                createTile("Camera", symbol: "camera.fill", tint: accent)
                createTile("Photo", symbol: "photo.on.rectangle.angled", tint: Color(hex: "#FFB020"))
                createTile("Text", symbol: "textformat", tint: Color(hex: "#FF2D87"))
            }
            Text("Stories disappear after 24 hours.")
                .font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func createTile(_ title: String, symbol: String, tint: Color) -> some View {
        Button(action: create) {
            VStack(spacing: ModulaSpacing.xs) {
                Image(systemName: symbol)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(tint.gradient, in: Circle())
                Text(title).font(.footnote.weight(.semibold)).foregroundStyle(.primary)
            }
            .frame(maxWidth: .infinity, minHeight: 88)
            .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous), interactive: true)
        }
        .buttonStyle(.modulaPress)
        .accessibilityLabel("Create \(title.lowercased()) story")
        .accessibilityIdentifier("community.stories.create.\(title.lowercased())")
    }

    private func section<Content: View>(_ title: String, count: Int? = nil, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(title).font(.headline)
                if let count {
                    Text("\(count)").font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(.secondary)
                }
            }
            content()
        }
    }

    private func open(_ group: StoryGroup) {
        HapticEngine.shared.play(.selection)
        if group.isComposerPlaceholder { create(); return }
        Task {
            if let route = await app.stories.destination(for: group) {
                app.navigation.push(route)
            }
        }
    }

    /// Create from the Community stories feed goes through the Create Story
    /// chooser (`.community(.createStory)`, mockup 6), which explains the
    /// flow and shows the honest banner when creation is unavailable. The
    /// chooser's own tiles then open the real composer (`.stories(.create)`).
    private func create() {
        HapticEngine.shared.play(.navigation)
        app.navigation.push(.community(.createStory))
    }
}

// MARK: - Create Story entry (mockup 6)

/// The Create Story chooser (mockup 6's entry points). This is a thin screen
/// over the real composer — `StoryCreateView` already IS the full-screen
/// create flow (camera, effects, text, stickers, library), so this view only
/// routes into it. Template / Music / Poll / Question have no composer
/// backing, so they are not offered as buttons here.
struct CommunityCreateStoryEntry: View {
    @Environment(AppEnvironment.self) private var app

    private var accent: Color { app.appearance.liveAccent }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Create Story").font(.title2.bold())
                    Text("Stories disappear after 24 hours.")
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                    Text("Start with").font(.headline)
                    HStack(spacing: 10) {
                        entryTile("Camera", symbol: "camera.fill", tint: accent)
                        entryTile("Photo", symbol: "photo.on.rectangle.angled", tint: Color(hex: "#FFB020"))
                        entryTile("Text", symbol: "textformat", tint: Color(hex: "#FF2D87"))
                    }
                }
                CommunityPanel {
                    VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                        Label("What happens next", systemImage: "info.circle")
                            .font(.subheadline.weight(.semibold))
                        Text("The story composer opens with the camera. Switch to the library for a photo or video, or pick Text to write one. Effects, stickers and layout live inside the composer.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                if !app.stories.capabilities.create {
                    CommunityStateBanner(message: "Story creation isn't available on this account yet.", symbol: "exclamationmark.triangle")
                }
            }
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.vertical, ModulaSpacing.sm)
        }
        .modulaCanvas()
        .modulaSoftScrollEdge()
        .navigationTitle("Create Story")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("community.stories.create.entry")
    }

    private func entryTile(_ title: String, symbol: String, tint: Color) -> some View {
        Button(action: create) {
            VStack(spacing: ModulaSpacing.xs) {
                Image(systemName: symbol)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 40, height: 40)
                    .background(tint.gradient, in: Circle())
                Text(title).font(.footnote.weight(.semibold)).foregroundStyle(.primary)
            }
            .frame(maxWidth: .infinity, minHeight: 88)
            .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous), interactive: true)
        }
        .buttonStyle(.modulaPress)
        .disabled(!app.stories.capabilities.create)
        .accessibilityLabel("Create \(title.lowercased()) story")
    }

    private func create() {
        HapticEngine.shared.play(.navigation)
        app.navigation.push(.stories(.create))
    }
}

// MARK: - Community post detail (collage 3: post detail with comments)

/// A community post, shown in its community context. The post card itself is
/// the shared `SharedFeedPostCard` (like / comment / repost / save / share all
/// work, and tapping it opens the full `PostDetailView`). This view adds the
/// community chip and a comments entry that pushes the real comments screen
/// (`.post(id, .comments)`). Wire it by presenting it from the community feed
/// — e.g. a sheet from the feed tab — or push it once a route case exists.
/// The full detail (comments thread, likes, reactions, shares, edit) already
/// lives in `PostDetailView`; this file does not duplicate it.
struct CommunityPostDetailView: View {
    let item: CommunityPost
    @Environment(AppEnvironment.self) private var app

    private var communityName: String? { app.communities.selectedCommunity?.summary.name }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: ModulaSpacing.md) {
                if let name = communityName {
                    Button {
                        app.navigation.push(.community(.modulaBuilders))
                        HapticEngine.shared.play(.navigation)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "person.3").font(.caption.weight(.semibold))
                            Text("Posted in \(name)").font(.subheadline.weight(.semibold))
                            Image(systemName: "chevron.right").font(.caption2.weight(.semibold))
                        }
                        .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("community.post.community")
                }
                SharedFeedPostCard(post: item.post, identifierPrefix: "community")
                Divider()
                Button {
                    app.navigation.push(.post(item.post.id, .comments))
                    HapticEngine.shared.play(.navigation)
                } label: {
                    HStack {
                        Label("Comments", systemImage: "text.bubble")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Text("\(item.post.replyCount)")
                            .font(.subheadline.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 6)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("community.post.comments")
            }
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.vertical, ModulaSpacing.sm)
        }
        .modulaCanvas()
        .modulaSoftScrollEdge()
        .navigationTitle("Post")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("community.post.detail")
    }
}

// MARK: - Create post sheet (collages 3–4)

/// The create-post sheet for a community: text + the real
/// `CommunityStore.createPost`. Photo / poll / tag / location attachments are
/// shown as "Soon" rows, not buttons — `createPost` is text-only today, and
/// there is no media/poll API behind them yet.
struct CommunityCreatePostSheet: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var posting = false

    private var canPost: Bool { app.communities.capabilities.canPost }
    private var communityName: String? { app.communities.selectedCommunity?.summary.name }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: ModulaSpacing.md) {
                    if let name = communityName {
                        HStack(spacing: ModulaSpacing.xs) {
                            CommunityMark()
                            VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                                Text(name).font(.headline)
                                Text("Public").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    if canPost {
                        TextField("Share with the community", text: $text, axis: .vertical)
                            .lineLimit(5...)
                            .font(.body)
                            .accessibilityIdentifier("community.create-post.text")
                        Divider()
                        soonRow("Add photos or videos", symbol: "photo.on.rectangle.angled")
                        soonRow("Poll", symbol: "chart.bar")
                        soonRow("Tag people", symbol: "person.crop.circle.badge.plus")
                        soonRow("Add location", symbol: "mappin.and.ellipse")
                    } else {
                        CommunityStateBanner(
                            message: app.communities.selectedCommunity?.summary.membership == .active
                                ? "Your community role does not allow posting."
                                : "Join to post, vote and RSVP.",
                            symbol: "person.3"
                        )
                        Button {
                            Task { await app.communities.join(signedIn: app.auth.isSignedIn) }
                        } label: {
                            Text("Join community")
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.modulaPress)
                        .modulaPrimaryCTA()
                        .disabled(app.communities.actionInProgress || !app.auth.isSignedIn)
                    }
                    if let message = app.communities.actionError {
                        CommunityStateBanner(message: message, symbol: "exclamationmark.triangle")
                    }
                }
                .padding(.horizontal, ModulaLayout.contentInset)
                .padding(.vertical, ModulaSpacing.sm)
            }
            .modulaCanvas()
            .navigationTitle("Create post")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Post") { post() }
                        .disabled(!canPost || text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || posting)
                }
            }
            .accessibilityIdentifier("community.create-post.sheet")
        }
    }

    private func soonRow(_ title: String, symbol: String) -> some View {
        HStack(spacing: ModulaSpacing.sm) {
            Image(systemName: symbol).font(.subheadline).foregroundStyle(.secondary).frame(width: 24)
            Text(title).font(.subheadline)
            Spacer()
            Text("Soon").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                .padding(.horizontal, ModulaSpacing.xs).padding(.vertical, 3)
                .background(Color.primary.opacity(0.08), in: Capsule())
        }
        .padding(.vertical, ModulaSpacing.xxs)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title), coming soon")
    }

    private func post() {
        posting = true
        Task {
            let ok = await app.communities.createPost(
                text: text,
                idempotencyKey: "community-post-\(UUID().uuidString.lowercased())"
            )
            posting = false
            if ok {
                HapticEngine.shared.play(.success)
                dismiss()
            } else {
                HapticEngine.shared.play(.failure)
            }
        }
    }
}

// MARK: - Single community event detail (mockup 9)

/// Detail screen for ONE community event (mockup 9). The event *list* already
/// exists as `CommunityEventView`; present this from an event card tap (sheet).
/// Join / Interested are the real RSVP (`CommunityStore.respond`); Share is
/// the real share sheet. There is NO agenda section on purpose:
/// `CommunityEvent` has no agenda items — that needs a backend field first
/// (see notes). There is no bookmark button either — there is no saved-events
/// API to back it.
///
/// Sheet presentation: this view sets a navigation title and a Close toolbar
/// button, so present it inside a `NavigationStack` at the sheet call site
/// (e.g. `.sheet(item:) { event in NavigationStack { CommunityEventDetailView(event: event) } ... }`).
struct CommunityEventDetailView: View {
    let event: CommunityEvent
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss

    private var accent: Color { app.appearance.liveAccent }
    private var communityName: String? { app.communities.selectedCommunity?.summary.name }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: ModulaSpacing.md) {
                hero
                if let message = app.communities.actionError {
                    CommunityStateBanner(message: message, symbol: "exclamationmark.triangle")
                }
                dateAndTitle
                responseRow
                infoCard
                about
            }
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.vertical, ModulaSpacing.sm)
        }
        .modulaCanvas()
        .modulaSoftScrollEdge()
        .navigationTitle("Community Event")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Close") { dismiss() }
            }
        }
        .accessibilityIdentifier("community.event.detail")
    }

    private var hero: some View {
        ZStack(alignment: .bottomLeading) {
            if let url = event.coverURL {
                ModulaRemoteImage(url: url, cacheKey: "community-event:\(event.id)") { phase in
                    switch phase {
                    case .success(let image): Image(uiImage: image).resizable().scaledToFill()
                    default: heroFallback
                    }
                }
                .frame(height: 230).frame(maxWidth: .infinity).clipped()
            } else {
                heroFallback
            }
            LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .center, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 6) {
                Text((communityName ?? "Community Event").uppercased())
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 10).frame(height: 24)
                    .modulaGlass(in: Capsule(), interactive: false)
                Text(event.title)
                    .font(.system(size: 30, weight: .bold, design: .rounded))
            }
            .foregroundStyle(.white).padding(18)
        }
        .frame(height: 230)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).strokeBorder(.white.opacity(0.25), lineWidth: 0.8))
        .shadow(color: .black.opacity(0.18), radius: 16, y: 8)
        .accessibilityElement(children: .combine)
    }

    private var heroFallback: some View {
        LinearGradient(colors: [accent.opacity(0.85), Color(hex: "#FF2D87").opacity(0.75)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
            .frame(height: 230).frame(maxWidth: .infinity)
    }

    private var dateAndTitle: some View {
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
    }

    private var responseRow: some View {
        HStack(spacing: 10) {
            responseButton("Going", response: .going, event: event)
            responseButton("Interested", response: .interested, event: event)
            ShareLink(item: event.location.onlineURL?.absoluteString
                      ?? "\(event.title) — \(event.startsAt.formatted(date: .abbreviated, time: .shortened))") {
                Image(systemName: "square.and.arrow.up").frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .modulaGlass(in: Circle(), interactive: true, specular: true)
            .accessibilityLabel("Share event")
            Spacer(minLength: 0)
        }
    }

    private func responseButton(_ title: String, response: CommunityEventResponse, event: CommunityEvent) -> some View {
        let selected = event.viewerResponse == response
        return Button {
            Task {
                await app.communities.respond(eventID: event.id, response: selected ? nil : response)
                HapticEngine.shared.play(app.communities.actionError == nil ? .success : .failure)
            }
        } label: {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, ModulaSpacing.sm).frame(minHeight: 44)
        }
        .buttonStyle(.plain)
        .foregroundStyle(selected ? Color.white : Color.primary)
        .modulaGlass(in: Capsule(), interactive: true, tint: selected ? accent : nil, prominent: selected, specular: true)
        .disabled(
            event.status != "scheduled" || app.communities.actionInProgress
                || !app.communities.capabilities.canVoteAndRSVP
        )
        .accessibilityIdentifier("community.event.detail.\(response.rawValue).\(event.id)")
    }

    private var infoCard: some View {
        CommunityPanel {
            VStack(alignment: .leading, spacing: 10) {
                CommunityInfoRow(symbol: "clock", tint: accent,
                                 title: timeRange,
                                 subtitle: event.timezone.isEmpty ? "Event time" : event.timezone)
                Divider()
                CommunityInfoRow(symbol: event.location.type == "online" ? "video" : "mappin.and.ellipse", tint: accent,
                                 title: event.location.name ?? locationLabel(event.location.type),
                                 subtitle: event.location.type == "online" ? "Live on Modula" : "Event location")
                Divider()
                CommunityInfoRow(symbol: "person.2", tint: accent,
                                 title: "\(event.goingCount) going · \(event.interestedCount) interested",
                                 subtitle: communityName.map { "Hosted by \($0)" } ?? "Hosted by this community")
            }
        }
    }

    private var about: some View {
        CommunityPanel {
            VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                Text("About this event").font(.headline)
                Text(event.description.isEmpty ? "No description has been added." : event.description)
                    .font(.subheadline).foregroundStyle(.secondary)
                // NOTE: no agenda section — `CommunityEvent` carries no agenda
                // items. An agenda needs a backend field (e.g. an ordered list
                // of { time, title } on the event) before this screen can show
                // one honestly.
            }
        }
    }

    private var timeRange: String {
        let start = event.startsAt.formatted(date: .abbreviated, time: .shortened)
        let end = event.endsAt.formatted(date: .omitted, time: .shortened)
        return "\(start) – \(end)"
    }

    private func locationLabel(_ type: String) -> String {
        switch type {
        case "online": "Online"
        case "inPerson": "In person"
        default: "To be announced"
        }
    }
}
