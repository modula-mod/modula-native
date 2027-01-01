import SwiftUI
import UIKit
import Observation
import PhotosUI
import ImageIO

// MARK: - Modula glass sheet kit (feed, summary and Discover option sheets)

/// Sheet body in the Modula look: a bold title, a glass close button and glass sections, in the app's
/// font design (sheets are a separate presentation tree, so the shell's `.fontDesign` is re-applied).
struct ModulaGlassSheetScaffold<Content: View>: View {
    let title: String
    var subtitle: String?
    var identifier: String
    @ViewBuilder var content: () -> Content
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title).font(.title2.weight(.bold)).accessibilityAddTraits(.isHeader)
                        if let subtitle {
                            Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 8)
                    ModulaCloseButton(size: 38)
                    .accessibilityIdentifier("\(identifier).close")
                }
                content()
            }
            .padding(.horizontal, 20)
            .padding(.top, 22)
            .padding(.bottom, 28)
        }
        .scrollBounceBehavior(.basedOnSize)
        .fontDesign(app.appearance.fontDesign)
        .accessibilityIdentifier(identifier)
    }
}

/// A titled glass group of rows.
struct ModulaGlassSheetSection<Content: View>: View {
    var title: String?
    var footer: String?
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(title).font(.footnote.weight(.semibold)).foregroundStyle(.secondary)
                    .padding(.leading, 4).accessibilityAddTraits(.isHeader)
            }
            VStack(spacing: 0) { content() }
                .frame(maxWidth: .infinity, alignment: .leading)
                .modulaGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous), interactive: false)
            if let footer {
                Text(footer).font(.caption).foregroundStyle(.secondary).padding(.horizontal, 4)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// Glass toggle row with an optional one-line explanation.
struct ModulaGlassToggleRow: View {
    let title: String
    var detail: String?
    var symbol: String
    @Binding var isOn: Bool
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        Toggle(isOn: $isOn) {
            HStack(spacing: 12) {
                ModulaGlassSheetIcon(symbol: symbol)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body.weight(.medium))
                    if let detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
                }
            }
        }
        .tint(.primary)
        .padding(.horizontal, 16).padding(.vertical, 12)
    }
}

/// Glass action row: icon, title, optional detail and a chevron.
struct ModulaGlassSheetIcon: View {
    let symbol: String
    @Environment(AppEnvironment.self) private var app
    var body: some View {
        Image(systemName: symbol)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.primary)
            .frame(width: 32, height: 32)
            .background(Circle().fill(app.appearance.liveAccent.opacity(0.12)))
            .accessibilityHidden(true)
    }
}

struct ModulaGlassRowDivider: View {
    var body: some View { Divider().padding(.leading, 60) }
}

extension HomeMode {
    var feedSymbol: String {
        switch self {
        case .following: "person.2.fill"
        case .forYou: "sparkles"
        case .modules: "shippingbox.fill"
        }
    }
    var feedBlurb: String {
        switch self {
        case .following: "People you follow"
        case .forYou: "Picked for you"
        case .modules: "Module updates"
        }
    }
}

enum ModulaPlural {
    /// "1 post", "2 posts".
    static func count(_ n: Int, _ singular: String, _ plural: String? = nil) -> String {
        "\(n.formatted()) \(n == 1 ? singular : (plural ?? singular + "s"))"
    }
}

// MARK: - Summary

/// Everything the "at a glance" sheet shows beyond the four headline
/// counts, computed from the posts actually loaded — nothing here is
/// estimated, fetched, or carried over from another feed.
struct HomeGlanceStats: Equatable {
    struct AuthorActivity: Identifiable, Equatable {
        let author: SocialAuthor
        let postCount: Int
        var id: String { author.id }
    }

    /// Most active authors, most posts first (display name breaks
    /// ties), top 3.
    let authors: [AuthorActivity]
    /// The loaded post with the most likes; nil when none has any.
    let mostLiked: SocialPost?
    /// Per-post media mix: every loaded post counted exactly once —
    /// a video post if it carries any video, else a photo post if it
    /// carries any other media, else text only. Sums to the loaded
    /// post count.
    let photoPosts: Int
    let videoPosts: Int
    let textOnlyPosts: Int
    /// Mean likes per loaded post.
    let likesPerPost: Double
    /// `likesPerPost` as a fraction of the most-liked post's count —
    /// the likes bar's scale, so a bar is always a real proportion.
    let likesPerPostFraction: Double
    /// Posts with media as a fraction of all loaded posts.
    let mediaShare: Double

    static func compute(from posts: [SocialPost]) -> HomeGlanceStats {
        var byAuthor: [String: (author: SocialAuthor, count: Int)] = [:]
        var photo = 0
        var video = 0
        var textOnly = 0
        var mostLiked: SocialPost?
        for post in posts {
            if let author = post.author {
                let entry = byAuthor[author.id] ?? (author: author, count: 0)
                byAuthor[author.id] = (author: entry.author, count: entry.count + 1)
            }
            if post.media.contains(where: \.isVideo) {
                video += 1
            } else if post.hasMedia {
                photo += 1
            } else {
                textOnly += 1
            }
            if post.likeCount > 0, post.likeCount > (mostLiked?.likeCount ?? 0) {
                mostLiked = post
            }
        }
        let authors = byAuthor.values
            .map { AuthorActivity(author: $0.author, postCount: $0.count) }
            .sorted { lhs, rhs in
                if lhs.postCount != rhs.postCount { return lhs.postCount > rhs.postCount }
                return lhs.author.displayName.localizedCaseInsensitiveCompare(rhs.author.displayName) == .orderedAscending
            }
            .prefix(3)
        let likes = posts.reduce(0) { $0 + $1.likeCount }
        let perPost = posts.isEmpty ? 0 : Double(likes) / Double(posts.count)
        let best = Double(mostLiked?.likeCount ?? 0)
        return HomeGlanceStats(
            authors: Array(authors),
            mostLiked: mostLiked,
            photoPosts: photo,
            videoPosts: video,
            textOnlyPosts: textOnly,
            likesPerPost: perPost,
            likesPerPostFraction: best > 0 ? perPost / best : 0,
            mediaShare: posts.isEmpty ? 0 : Double(posts.filter(\.hasMedia).count) / Double(posts.count)
        )
    }
}

struct HomeSummarySheet: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss

    private var feedID: String {
        if case .home(let feedID) = app.navigation.currentRoute { return feedID }
        return "following"
    }

    /// The social mode behind the current feed; the summary is a social-feed
    /// summary, so a server feed aggregates its own loaded posts instead.
    private var mode: HomeMode { HomeMode(rawValue: feedID) ?? .forYou }
    private var isServerFeed: Bool { HomeMode(rawValue: feedID) == nil }

    private var feedTitle: String {
        if let feed = app.feeds.feed(id: feedID) { return feed.title }
        // Before the feed list loads, the title comes from the feed id
        // itself — never another feed's title (For You) and never the raw id.
        return HomeFeedSegment.unloaded(id: feedID).title
    }

    /// The posts this sheet may describe: the ones loaded for this feed
    /// right now, from the same source the headline summary reads.
    private var loadedPosts: [SocialPost] {
        if isServerFeed {
            return app.feeds.detailState(for: feedID).items.compactMap { item -> SocialPost? in
                if case .post(let post) = item.payload { return post }
                return nil
            }
        }
        return app.home.visiblePosts(for: mode)
    }

    private var summary: FeedSummary {
        if isServerFeed {
            return FeedSummary.aggregate(from: loadedPosts, rankingVersion: nil)
        }
        return app.home.summary(for: mode)
    }

    var body: some View {
        let summary = self.summary
        let glance = HomeGlanceStats.compute(from: loadedPosts)
        ModulaGlassSheetScaffold(
            title: "\(feedTitle) at a glance",
            subtitle: summary.postCount == 0 ? nil : "Across the \(ModulaPlural.count(summary.postCount, "post")) loaded right now.",
            identifier: "home.summary"
        ) {
            if summary.postCount == 0 {
                VStack(spacing: 10) {
                    Image(systemName: "text.bubble").font(.largeTitle).foregroundStyle(.secondary)
                    Text("Nothing loaded yet").font(.headline)
                    Text("Pull to refresh \(feedTitle), then check back here.")
                        .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 28)
                .modulaGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous), interactive: false)
            } else {
                statStrip(summary: summary, glance: glance)
                if let mostLiked = glance.mostLiked {
                    ModulaGlassSheetSection(title: "Most liked post") {
                        mostLikedRow(mostLiked)
                    }
                }
                if !glance.authors.isEmpty {
                    ModulaGlassSheetSection(title: "Most active") {
                        ForEach(Array(glance.authors.enumerated()), id: \.element.id) { i, activity in
                            if i > 0 { ModulaGlassRowDivider() }
                            authorRow(activity, topCount: glance.authors.first?.postCount ?? 1)
                        }
                    }
                }
                ModulaGlassSheetSection(title: "Media mix") {
                    mediaMix(summary: summary, glance: glance)
                }
            }
        }
    }

    // MARK: Compact stat strip

    /// The four headline counts in one compact card — a quarter of the
    /// old 2x2 grid's height — with two proportional bars underneath.
    private func statStrip(summary: FeedSummary, glance: HomeGlanceStats) -> some View {
        ModulaGlassSheetSection {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 8) {
                    miniStat("Posts", summary.postCount, "text.alignleft")
                    miniStat("Likes", summary.likeCount, "heart.fill")
                    miniStat("Replies", summary.replyCount, "bubble.left.and.bubble.right.fill")
                    miniStat("With media", summary.mediaCount, "photo.fill")
                }
                Divider()
                microBar(
                    label: "Likes per post",
                    detail: "\(glance.likesPerPost.formatted(.number.precision(.fractionLength(1)))) on average",
                    fraction: glance.likesPerPostFraction
                )
                microBar(
                    label: "Media share",
                    detail: "\(summary.mediaCount) of \(summary.postCount)",
                    fraction: glance.mediaShare
                )
                if summary.moduleCount > 0 {
                    Text("Including \(ModulaPlural.count(summary.moduleCount, "module post")).")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
    }

    private func miniStat(_ title: String, _ value: Int, _ symbol: String) -> some View {
        VStack(spacing: 3) {
            Image(systemName: symbol)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(value.formatted())
                .font(.title3.weight(.bold))
                .monospacedDigit()
                .contentTransition(.numericText())
            Text(title)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title), \(value)")
    }

    private func microBar(label: String, detail: String, fraction: Double) -> some View {
        HStack(spacing: 10) {
            Text(label)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .frame(width: 76, alignment: .leading)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.secondary.opacity(0.18))
                    Capsule().fill(Color.primary.opacity(0.55))
                        .frame(width: max(0, min(1, fraction)) * geo.size.width)
                }
            }
            .frame(height: 4)
            Text(detail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(label), \(detail)")
    }

    // MARK: Most liked post

    /// Opens the post itself: the feed has no scroll-to-post mechanism,
    /// so the row goes to the post's own page rather than pretending
    /// to jump within the feed.
    private func mostLikedRow(_ post: SocialPost) -> some View {
        Button {
            dismiss()
            app.navigation.open(.post(post.id, .root))
        } label: {
            HStack(spacing: 12) {
                if let author = post.author {
                    ModulaAvatar(
                        initials: String(author.displayName.prefix(2)).uppercased(),
                        url: author.avatarURL, size: 32, name: author.displayName
                    )
                }
                VStack(alignment: .leading, spacing: 2) {
                    if let author = post.author {
                        Text(author.displayName).font(.body.weight(.medium)).lineLimit(1)
                    }
                    if let text = post.text, !text.isEmpty {
                        Text(text).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                    } else if post.hasMedia {
                        Text("Media post").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
                Label(post.likeCount.formatted(), systemImage: "heart.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(ModulaPressStyle(scale: 0.98, haptic: .navigation))
        .accessibilityLabel("Most liked post by \(post.author?.displayName ?? "an unknown author"), \(ModulaPlural.count(post.likeCount, "like"))")
        .accessibilityHint("Opens the post")
        .accessibilityIdentifier("home.summary.most-liked")
    }

    // MARK: Most active

    private func authorRow(_ activity: HomeGlanceStats.AuthorActivity, topCount: Int) -> some View {
        Button {
            dismiss()
            app.navigation.open(.profile(activity.author.routeID, .overview))
        } label: {
            HStack(spacing: 12) {
                ModulaAvatar(
                    initials: String(activity.author.displayName.prefix(2)).uppercased(),
                    url: activity.author.avatarURL, size: 32, name: activity.author.displayName
                )
                VStack(alignment: .leading, spacing: 4) {
                    Text(activity.author.displayName)
                        .font(.body.weight(.medium))
                        .lineLimit(1)
                        .foregroundStyle(.primary)
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.secondary.opacity(0.18)).frame(width: 72, height: 4)
                        Capsule().fill(Color.primary.opacity(0.55))
                            .frame(width: 72 * (topCount > 0 ? Double(activity.postCount) / Double(topCount) : 0), height: 4)
                    }
                }
                Spacer(minLength: 0)
                Text(ModulaPlural.count(activity.postCount, "post"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(ModulaPressStyle(scale: 0.98, haptic: .navigation))
        .accessibilityLabel("\(activity.author.displayName), \(ModulaPlural.count(activity.postCount, "post"))")
        .accessibilityHint("Opens their identity")
        .accessibilityIdentifier("home.summary.author.\(activity.author.id)")
    }

    // MARK: Media mix

    /// One segmented bar, segments exactly proportional to the loaded
    /// posts in each bucket, with the counts beside it.
    private func mediaMix(summary: FeedSummary, glance: HomeGlanceStats) -> some View {
        let total = Double(max(1, summary.postCount))
        return VStack(alignment: .leading, spacing: 10) {
            GeometryReader { geo in
                HStack(spacing: 2) {
                    if glance.videoPosts > 0 {
                        Capsule().fill(Color.primary.opacity(0.85))
                            .frame(width: geo.size.width * Double(glance.videoPosts) / total)
                    }
                    if glance.photoPosts > 0 {
                        Capsule().fill(Color.primary.opacity(0.5))
                            .frame(width: geo.size.width * Double(glance.photoPosts) / total)
                    }
                    if glance.textOnlyPosts > 0 {
                        Capsule().fill(Color.secondary.opacity(0.3))
                            .frame(width: geo.size.width * Double(glance.textOnlyPosts) / total)
                    }
                }
            }
            .frame(height: 8)
            HStack(spacing: 14) {
                mixLegend(symbol: "video.fill", label: "Videos", count: glance.videoPosts)
                mixLegend(symbol: "photo.fill", label: "Photos", count: glance.photoPosts)
                mixLegend(symbol: "text.alignleft", label: "Text only", count: glance.textOnlyPosts)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Media mix: \(glance.videoPosts) videos, \(glance.photoPosts) with photos, \(glance.textOnlyPosts) text only")
    }

    private func mixLegend(symbol: String, label: String, count: Int) -> some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).font(.caption2).foregroundStyle(.secondary)
            Text(label).font(.caption.weight(.medium))
            Text(count.formatted()).font(.caption).foregroundStyle(.secondary).monospacedDigit()
        }
    }
}

// MARK: - Feeds (switcher + display options + following)

/// Former "Tools" sheet: refresh and Manage following now live in the Feeds sheet / accessory once each.
typealias HomeFeedToolsSheet = HomeFeedsSheet

extension Notification.Name {
    /// The Feeds sheet (and the Home Board section) asking Home to
    /// show its Board. The Board is Home-local state, not a route or
    /// a feed, so this is the one hand-off; Home owns the state and
    /// answers it by presenting the Board as a full-body panel.
    static let modulaHomeShowBoard = Notification.Name("modula.home.showBoard")
}

struct HomeFeedsSheet: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss

    /// The feed the sheet manages, by id — display options are per feed,
    /// not per mode.
    private var feedID: String {
        if case .home(let feedID) = app.navigation.currentRoute { return feedID }
        return "following"
    }

    private var feedTitle: String {
        if let feed = app.feeds.feed(id: feedID) { return feed.title }
        // Before the feed list loads, the title comes from the feed id
        // itself — never the raw id ("video") and never another feed's title.
        return HomeFeedSegment.unloaded(id: feedID).title
    }

    /// One card in the sheet: a feed's title + blurb + symbol, and whether
    /// it is in the Home segments (`nil` before the feed list loads, when
    /// membership is unknown and the toggle is hidden).
    private struct SheetFeedCard: Identifiable {
        let id: String
        let title: String
        let blurb: String
        let symbol: String
        let pinned: Bool?
    }

    /// All My Feeds in pin order; before the list loads, the three Home
    /// modes, as today.
    private var sheetCards: [SheetFeedCard] {
        // Board first, exactly as in the tabs: it was missing from this
        // grid altogether. Never pinned or unpinned -- pins are feed
        // state and the Board is not a feed.
        let board = SheetFeedCard(id: "board", title: "Board", blurb: "Your widgets and console", symbol: "square.grid.2x2", pinned: nil)
        if app.feeds.myFeeds.isEmpty {
            return [board] + HomeMode.allCases.map {
                SheetFeedCard(id: $0.rawValue, title: $0.heroSubtitle, blurb: $0.feedBlurb, symbol: $0.feedSymbol, pinned: nil)
            }
        }
        return [board] + app.feeds.myFeeds.map { feed in
            let blurb = HomeMode(rawValue: feed.id)?.feedBlurb ?? feed.description
            return SheetFeedCard(id: feed.id, title: feed.title, blurb: blurb, symbol: feed.symbol, pinned: app.feeds.isSegmentMember(feed))
        }
    }

    var body: some View {
        let options = app.home.displayOptions(for: feedID)
        ModulaGlassSheetScaffold(title: "Feeds", identifier: "home.feeds") {
            ModulaGlassGroup(spacing: 10) {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    ForEach(sheetCards) { card in feedCard(card) }
                }
            }
            ModulaGlassSheetSection(title: "Show in \(feedTitle)") {
                ModulaGlassToggleRow(title: "Media only", detail: "Photos and videos", symbol: "photo.on.rectangle", isOn: Binding(
                    get: { options.mediaOnly },
                    set: { value in
                        var next = options
                        next.mediaOnly = value
                        app.home.setDisplayOptions(next, for: feedID)
                        HapticEngine.shared.play(.selection)
                    }
                ))
                .accessibilityIdentifier("home.feeds.media-only")
                ModulaGlassRowDivider()
                ModulaGlassToggleRow(title: "Hide module posts", detail: "Only posts from people", symbol: "shippingbox", isOn: Binding(
                    get: { options.hideModules },
                    set: { value in
                        var next = options
                        next.hideModules = value
                        app.home.setDisplayOptions(next, for: feedID)
                        HapticEngine.shared.play(.selection)
                    }
                ))
                .accessibilityIdentifier("home.feeds.hide-modules")
            }
            ModulaGlassSheetSection {
                ModulaListRow(title: "Manage following", subtitle: "Find people to follow or unfollow", symbol: "person.2", insets: true, action: {
                    dismiss()
                    app.navigation.open(.discover(.people))
                    HapticEngine.shared.play(.navigation)
                })
                .accessibilityIdentifier("home.feeds.following")
                ModulaGlassRowDivider()
                ModulaListRow(
                    title: "Muted words",
                    subtitle: app.home.mutedWords.isEmpty ? "Hide posts that mention a word or #tag" : "\(app.home.mutedWords.count) muted",
                    symbol: "text.badge.xmark",
                    insets: true,
                    action: {
                        dismiss()
                        app.navigation.open(.settings(.safety(.muted)))
                        HapticEngine.shared.play(.navigation)
                    }
                )
                .accessibilityIdentifier("home.feeds.muted-words")
                ModulaGlassRowDivider()
                ModulaListRow(
                    title: "All feeds",
                    subtitle: "Your saved timelines",
                    symbol: "rectangle.stack",
                    insets: true,
                    action: {
                        dismiss()
                        app.navigation.open(.feeds(.list))
                        HapticEngine.shared.play(.navigation)
                    }
                )
                .accessibilityIdentifier("home.feeds.all-feeds")
            }
        }
        .task { await app.feeds.loadMyFeedsIfNeeded() }
    }

    /// Tapping a card selects the feed in Home, in place, and dismisses;
    /// the pin button is a sibling (never nested inside the card button),
    /// so pinning never selects by accident. The pin reflects segment
    /// membership, not the server pin, so one tap adds or removes the feed
    /// from the segments.
    private func feedCard(_ card: SheetFeedCard) -> some View {
        let selected = card.id == feedID
        let accent = app.appearance.liveAccent
        return ZStack(alignment: .bottomTrailing) {
            Button {
                if card.id == "board" {
                    NotificationCenter.default.post(name: .modulaHomeShowBoard, object: nil)
                } else {
                    app.navigation.replaceContext(with: .home(card.id))
                }
                HapticEngine.shared.play(.navigation)
                dismiss()
            } label: {
                VStack(alignment: .leading, spacing: 10) {
                    Image(systemName: card.symbol)
                        .font(.headline)
                        .foregroundStyle(selected ? .white : accent)
                        .frame(width: 36, height: 36)
                        .background(Circle().fill(selected ? AnyShapeStyle(accent.gradient) : AnyShapeStyle(accent.opacity(0.12))))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(card.title).font(.subheadline.weight(.bold)).foregroundStyle(.primary).lineLimit(1).minimumScaleFactor(0.8)
                        // No truncation: the blurb wraps to as many lines as it needs (was cut at two).
                        Text(card.blurb).font(.caption2).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 112, alignment: .topLeading)
                .padding(12)
                .overlay(alignment: .topTrailing) {
                    if selected {
                        Image(systemName: "checkmark.circle.fill").font(.subheadline).foregroundStyle(.primary).padding(10)
                    }
                }
                .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
            .buttonStyle(.plain)
            .modulaGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: true,
                         tint: selected ? accent.opacity(0.18) : nil)
            .accessibilityLabel("\(card.title). \(card.blurb)")
            .accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityIdentifier("home.feeds.\(card.id)")
            if let pinned = card.pinned {
                Button {
                    toggleSegmentMembership(card)
                } label: {
                    Image(systemName: pinned ? "pin.fill" : "pin")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(pinned ? accent : .secondary)
                        .frame(width: 28, height: 28)
                        .background(Circle().fill(Color.secondary.opacity(0.12)))
                        // A 28 pt pin in the corner of a card was the
                        // smallest target on Home; 44 pt to tap.
                        .frame(width: ModulaLayout.minimumTouch, height: ModulaLayout.minimumTouch)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(app.feeds.pinBusyID == card.id)
                .accessibilityLabel(pinned ? "Unpin \(card.title)" : "Pin \(card.title)")
                .accessibilityIdentifier("home.feeds.\(card.id).pin")
                .padding(8)
            }
        }
    }

    private func toggleSegmentMembership(_ card: SheetFeedCard) {
        guard let feed = app.feeds.feed(id: card.id) else { return }
        if app.auth.isSignedIn {
            Task { await app.feeds.toggleSegmentMembership(feed) }
            HapticEngine.shared.play(.selection)
        } else {
            app.navigation.requestAuthentication(returningTo: .home(card.id))
            HapticEngine.shared.play(.navigation)
        }
    }
}

// MARK: - Board (t240u): a home-screen-style console of widgets

/// Widget footprint on the 4-column Board grid.
enum BoardWidgetSize: String, Codable, CaseIterable, Identifiable, Sendable {
    case small, medium, large, extraLarge, circle, pill, tall
    var id: Self { self }
    var title: String {
        switch self {
        case .small: "Small"
        case .medium: "Medium"
        case .large: "Large"
        case .extraLarge: "Extra Large"
        case .circle: "Circle"
        case .pill: "Pill"
        case .tall: "Tall"
        }
    }
    /// Columns × rows on the 4-column grid.
    var span: (w: Int, h: Int) {
        switch self {
        case .small, .circle: (2, 2)
        case .medium: (4, 2)
        case .large: (4, 4)
        case .extraLarge: (4, 6)
        case .pill: (4, 1)
        case .tall: (2, 4)
        }
    }
    var isCompact: Bool { self == .small || self == .circle || self == .pill }
}

/// Every built-in widget. Modules add theirs through `ModuleWidgetManifest` (capability-gated).
enum BoardWidgetKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case clock, worldClock, activity, weather, today, notes, battery, moliboo, messages, streak
    case quickActions, modules, nowPlaying, photos, countdown, stopwatch, callsFavourites, connectNumber
    case focus, decide, quote, breathe, water, yearProgress
    case habit, calculator, converter, photoFrame
    case molibooCare, drafts
    case trending
    /// Round 16: on-device Mood journal and Tally counter (BoardRound16Widgets.swift).
    case mood, tally
    /// Round 19: Sticky note and Next Event (BoardRound19Widgets.swift).
    case sticky, nextEvent
    /// Round 29: Dice and Moon phase (BoardRound29Widgets.swift).
    case dice, moonPhase
    /// Round 40: Month calendar and Weekend countdown (BoardRound40Widgets.swift).
    case month, weekend
    /// Round 48: Checklist and Day (BoardRound48Widgets.swift).
    case checklist, dayLeft
    /// Round 56: Week number and Days since (BoardRound56Widgets.swift).
    case weekNumber, daysSince
    /// 2026-12-14 Board overhaul: the real Modula surfaces the Board was
    /// missing. Raw values are the stored ids — never rename a case.
    case notifications, inMail, scheduled, recents, stories
    /// Find 447: the private long-range day grid, opt-in from the gallery.
    case dayHeatmap
    /// 2026-12-17 widget overhaul: Home's own sections as widgets — one
    /// widget system, not two. Raw values are the stored ids — never rename a case.
    case greeting, composer, connect, reels
    var id: Self { self }

    var title: String {
        switch self {
        case .clock: "Clock"
        case .worldClock: "World Clock"
        case .activity: "Time in modula"
        case .weather: "Weather"
        case .today: "Today"
        case .notes: "Notes"
        case .battery: "Battery"
        case .moliboo: "Moliboo"
        case .messages: "Messages"
        case .streak: "Streak"
        case .quickActions: "Quick Actions"
        case .modules: "Modules"
        case .nowPlaying: "Now Playing"
        case .photos: "Memories"
        case .countdown: "Countdown"
        case .stopwatch: "Stopwatch"
        case .callsFavourites: "Favourites"
        case .connectNumber: "modula Number"
        case .focus: "Focus"
        case .decide: "Decide"
        case .quote: "Daily line"
        case .breathe: "Breathe"
        case .water: "Water"
        case .yearProgress: "Year"
        case .habit: "Habit"
        case .calculator: "Calculator"
        case .converter: "Converter"
        case .photoFrame: "Photo Frame"
        case .molibooCare: "Moliboo Care"
        case .drafts: "Drafts"
        case .trending: "Trending"
        case .mood: "Mood"
        case .tally: "Tally"
        case .sticky: "Sticky"
        case .nextEvent: "Next Event"
        case .dice: "Dice"
        case .moonPhase: "Moon"
        case .month: "Month"
        case .weekend: "Weekend"
        case .checklist: "Checklist"
        case .dayLeft: "Day"
        case .weekNumber: "Week"
        case .daysSince: "Since"
        case .notifications: "Notifications"
        case .inMail: "In-Mail"
        case .scheduled: "Scheduled"
        case .recents: "Recents"
        case .stories: "Stories"
        case .dayHeatmap: "Your Days"
        case .greeting: "Greeting"
        case .composer: "What's on your mind?"
        case .connect: "modula Connect"
        case .reels: "Reels"
        }
    }

    var symbol: String {
        switch self {
        case .clock: "clock"
        case .worldClock: "globe"
        case .activity: "chart.bar.fill"
        case .weather: "cloud.sun.fill"
        case .today: "calendar"
        case .notes: "note.text"
        case .battery: "battery.75percent"
        case .moliboo: "pawprint.fill"
        case .messages: "bubble.left.and.bubble.right.fill"
        case .streak: "flame.fill"
        case .quickActions: "square.grid.2x2.fill"
        case .modules: "shippingbox.fill"
        case .nowPlaying: "music.note"
        case .photos: "photo.on.rectangle"
        case .countdown: "hourglass"
        case .stopwatch: "stopwatch"
        case .callsFavourites: "star.fill"
        case .connectNumber: "antenna.radiowaves.left.and.right"
        case .focus: "timer"
        case .decide: "dice"
        case .quote: "quote.opening"
        case .breathe: "wind"
        case .water: "drop.fill"
        case .yearProgress: "chart.pie.fill"
        case .habit: "checkmark.seal.fill"
        case .calculator: "plus.forwardslash.minus"
        case .converter: "arrow.left.arrow.right"
        case .photoFrame: "photo.fill"
        case .molibooCare: "heart.fill"
        case .drafts: "doc.text.fill"
        case .trending: "number"
        case .mood: "face.smiling"
        case .tally: "plus.forwardslash.minus"
        case .sticky: "note"
        case .nextEvent: "calendar.badge.clock"
        case .dice: "die.face.5"
        case .moonPhase: "moonphase.waxing.gibbous"
        case .month: "calendar"
        case .weekend: "sun.max"
        case .checklist: "checklist"
        case .dayLeft: "sun.horizon"
        case .weekNumber: "calendar.badge.clock"
        case .daysSince: "calendar.badge.checkmark"
        case .notifications: "bell.fill"
        case .inMail: "envelope.fill"
        case .scheduled: "clock.badge.checkmark"
        case .recents: "clock.arrow.circlepath"
        case .stories: "circle.dashed"
        case .dayHeatmap: "square.grid.3x3.fill"
        case .greeting: "sun.max.fill"
        case .composer: "square.and.pencil"
        case .connect: "antenna.radiowaves.left.and.right"
        case .reels: "play.rectangle.fill"
        }
    }

    var blurb: String {
        switch self {
        case .clock: "Analog or digital, with seconds"
        case .worldClock: "Three cities at a glance"
        case .activity: "Your time in modula today"
        case .weather: "Not available — modula has no weather service"
        case .today: "Date, week and day progress"
        case .notes: "A note you pin to the Board"
        case .battery: "Battery level and charging"
        case .moliboo: "Your companion, on the Board"
        case .messages: "Unread chats"
        case .streak: "Days in a row"
        case .quickActions: "Write, search, chats, calls"
        case .modules: "Jump into your modules"
        case .nowPlaying: "Apple Music: what's playing, with controls"
        case .photos: "On this day: a photo from past years"
        case .countdown: "Days until something good"
        case .stopwatch: "Start, stop, lap"
        case .callsFavourites: "Call your favourites"
        case .connectNumber: "Not available — no modula Number has been issued"
        case .focus: "A focus timer with a ring"
        case .decide: "Flip a coin, roll a die, yes or no"
        case .quote: "A short line for the day, with no claimed author"
        case .breathe: "A one-minute breathing guide"
        case .water: "Tap to log a glass, resets daily"
        case .yearProgress: "How much of the year has gone"
        case .habit: "Tick off a daily habit, keep the streak"
        case .calculator: "A quick calculator"
        case .converter: "Length, weight, temperature, volume"
        case .photoFrame: "A photo from your library"
        case .molibooCare: "Streak and your next achievement"
        case .drafts: "Unfinished posts — pick up where you left off"
        case .trending: "Top tags people are posting right now"
        case .mood: "Log how today feels, see your week"
        case .tally: "Count anything — tap +, hold to reset"
        case .sticky: "A coloured sticky note, a little tilted"
        case .nextEvent: "Your next calendar event and how soon it is"
        case .dice: "Tap to roll two dice"
        case .moonPhase: "Tonight's moon phase and the next full moon"
        case .month: "This month at a glance, today highlighted"
        case .weekend: "How long until the weekend"
        case .checklist: "Up to five things for today — tap to tick"
        case .dayLeft: "How much of your waking day is left"
        case .weekNumber: "Week number, day of the week and weeks left this year"
        case .daysSince: "Days since a date you pick"
        case .notifications: "Unread notifications and the latest ones"
        case .inMail: "Unread In-Mail and your latest threads"
        case .scheduled: "Your next scheduled post, and any that failed"
        case .recents: "Places you opened recently on this iPhone"
        case .stories: "Stories from you and people you follow"
        case .dayHeatmap: "Your days in modula, private on this iPhone"
        case .greeting: "The time of day, your name and the date"
        case .composer: "Start a post, photo, video or article"
        case .connect: "A look at phone numbers inside modula"
        case .reels: "Short videos in modula"
        }
    }

    var sizes: [BoardWidgetSize] {
        switch self {
        case .quickActions: [.medium, .small, .pill]
        case .callsFavourites, .messages: [.medium, .small, .large, .pill]
        case .clock: [.small, .circle, .medium, .large, .pill]
        case .notes: [.small, .medium, .large, .tall]
        case .today: [.small, .medium, .large, .tall]
        case .moliboo: [.small, .circle, .medium, .large, .tall]
        case .focus: [.small, .circle, .medium, .pill, .large]
        case .decide: [.small, .circle, .medium]
        case .quote: [.medium, .small, .large, .pill]
        case .breathe: [.small, .circle, .medium, .large]
        case .water: [.small, .circle, .medium, .pill]
        case .yearProgress: [.small, .circle, .medium, .pill]
        case .habit: [.small, .medium, .pill, .circle]
        case .calculator: [.large, .tall]
        case .converter: [.medium, .large]
        case .photoFrame: [.small, .medium, .large, .tall, .circle]
        case .molibooCare: [.small, .medium]
        case .drafts: [.medium, .small, .large]
        case .trending: [.medium, .large]
        case .mood: [.medium, .small, .large, .circle, .pill]
        case .tally: [.small, .circle, .medium, .pill]
        case .sticky: [.small, .medium, .large, .tall]
        case .nextEvent: [.medium, .small, .large, .pill]
        case .dice: [.small, .medium, .circle, .pill]
        case .moonPhase: [.small, .circle, .medium, .large, .pill]
        case .month: [.large, .small, .medium, .circle, .pill, .tall]
        case .weekend: [.small, .medium, .circle, .pill]
        case .checklist: [.medium, .small, .large, .tall, .circle, .pill]
        case .dayLeft: [.small, .medium, .circle, .pill]
        case .weekNumber: [.small, .circle, .medium, .pill]
        case .daysSince: [.small, .circle, .medium, .pill]
        case .photos: [.small, .medium, .large, .tall, .circle]
        case .nowPlaying: [.medium, .small, .large, .pill]
        case .notifications, .inMail: [.medium, .small, .large, .pill]
        case .scheduled: [.medium, .small, .large]
        case .recents: [.medium, .large, .small]
        case .stories: [.medium, .small, .large, .pill]
        case .dayHeatmap: [.medium, .large]
        case .greeting: [.medium, .small, .large, .pill]
        case .composer: [.medium, .pill]
        case .connect: [.medium, .small, .pill]
        case .reels: [.medium, .small, .pill]
        default: [.small, .medium, .circle, .pill, .large]
        }
    }

    var defaultSize: BoardWidgetSize { sizes[0] }

    /// Widgets with no real data source. They are not offered in the
    /// gallery or a Smart Stack any more; a tile somebody already has
    /// keeps rendering, saying plainly that it is not available and how
    /// to remove it, and never shows an invented number or forecast.
    var isGated: Bool { self == .weather || self == .connectNumber }

    /// Account-scoped surfaces whose stores are not acting-aware: the
    /// reads behind them carry no `X-Acting-Actor` (that header is sent
    /// per write, see `GreenfieldClient`), so while acting as another
    /// identity they would show the main account's private data. Those
    /// tiles pause instead, until the stores themselves become
    /// acting-aware. Device and Board-local widgets (clocks, notes,
    /// calendar, photos, time in Modula) are this iPhone's, not an
    /// identity's, and keep working.
    var pausesWhileActing: Bool {
        switch self {
        case .notifications, .messages, .inMail, .scheduled, .drafts,
             .modules, .moliboo, .molibooCare, .stories, .recents,
             .trending, .callsFavourites, .dayHeatmap:
            true
        default:
            false
        }
    }

    /// The gallery, in order: real Modula surfaces first, then the useful
    /// device widgets, with the near-duplicate date cards last rather
    /// than ahead of everything the app actually knows. Gated kinds are
    /// absent. A test pins that this is every non-gated kind, once.
    static let galleryOrder: [BoardWidgetKind] = [
        .notifications, .greeting, .messages, .inMail, .composer, .molibooCare,
        .moliboo, .drafts, .scheduled, .modules, .stories, .recents, .connect,
        .reels, .trending,
        .callsFavourites, .quickActions, .activity, .dayHeatmap, .streak,
        .nextEvent, .notes, .sticky, .checklist, .focus, .clock,
        .worldClock, .battery, .stopwatch, .countdown, .calculator,
        .converter, .tally, .habit, .mood, .water, .breathe,
        .nowPlaying, .photos, .photoFrame, .quote, .decide, .dice,
        .moonPhase, .today, .month, .weekend, .dayLeft, .weekNumber,
        .yearProgress, .daysSince
    ]
}

struct BoardWidget: Codable, Identifiable, Equatable, Hashable, Sendable {
    var id: String = UUID().uuidString
    var kind: BoardWidgetKind
    var size: BoardWidgetSize
    var settings: [String: String] = [:]
    /// Extra kinds you swipe through in a Smart Stack (the main `kind` comes first).
    var stack: [BoardWidgetKind] = []

    var kinds: [BoardWidgetKind] { [kind] + stack }
    func setting(_ key: String, _ fallback: String) -> String { settings[key] ?? fallback }
}

struct BoardPage: Codable, Identifiable, Equatable, Sendable {
    var id: String = UUID().uuidString
    var name: String
    var widgets: [BoardWidget]
}

struct BoardLayout: Codable, Equatable, Sendable {
    /// Moves a widget to the end of another page. False when either is missing or it's already there.
    @discardableResult
    mutating func moveWidget(_ id: String, toPage pageID: String) -> Bool {
        guard let to = pages.firstIndex(where: { $0.id == pageID }),
              let from = pages.firstIndex(where: { page in page.widgets.contains { $0.id == id } }),
              from != to,
              let j = pages[from].widgets.firstIndex(where: { $0.id == id }) else { return false }
        let moving = pages[from].widgets.remove(at: j)
        pages[to].widgets.append(moving)
        return true
    }

    var pages: [BoardPage]
    /// "spectral" or a nature scene raw value; "none" for the plain canvas.
    var wallpaper = "spectral"
    var showsLabels = true

    /// A NEW Board starts with Modula itself — what is waiting for you,
    /// your Moliboo, what you were writing — and keeps the clocks on the
    /// second page. This is only ever the starting point for a layout
    /// that does not exist yet (or an explicit Reset Board): a saved
    /// layout is loaded exactly as saved, never migrated, topped up or
    /// rearranged.
    static let `default` = BoardLayout(pages: [
        BoardPage(name: "Console", widgets: [
            BoardWidget(kind: .notifications, size: .medium),
            BoardWidget(kind: .messages, size: .small),
            BoardWidget(kind: .molibooCare, size: .small),
            BoardWidget(kind: .drafts, size: .medium),
            BoardWidget(kind: .scheduled, size: .medium),
            BoardWidget(kind: .nextEvent, size: .medium),
            BoardWidget(kind: .modules, size: .medium)
        ]),
        BoardPage(name: "Life", widgets: [
            BoardWidget(kind: .clock, size: .small, settings: ["style": "analog"]),
            BoardWidget(kind: .today, size: .small),
            BoardWidget(kind: .quickActions, size: .medium),
            BoardWidget(kind: .activity, size: .medium),
            BoardWidget(kind: .battery, size: .small),
            BoardWidget(kind: .moliboo, size: .small),
            BoardWidget(kind: .stopwatch, size: .pill)
        ])
    ])
}

/// Contract for module-provided widgets (Board now, iOS Home Screen later via WidgetKit).
/// A module's manifest may list these under `widgets`; the host only shows ones whose
/// `capability` the server grants. Rendering runs through the module runtime snapshot API
/// (not built yet), so module widgets are listed but not drawn today.
struct ModuleWidgetManifest: Codable, Identifiable, Hashable, Sendable {
    struct SettingField: Codable, Hashable, Sendable {
        var key: String
        var title: String
        /// "text", "toggle", "choice", "date"
        var type: String
        var options: [String]? = nil
        var defaultValue: String? = nil
    }
    var moduleID: String
    var widgetID: String
    var title: String
    var sizes: [BoardWidgetSize]
    var capability: String?
    /// Minimum refresh interval the host honours (seconds, ≥ 300 on the Home Screen).
    var refreshSeconds: Int = 900
    var settings: [SettingField] = []
    /// Deep link opened when the widget is tapped, e.g. modula://module/<id>/path.
    var deepLink: String?
    var id: String { "\(moduleID)/\(widgetID)" }
}

enum BoardWidgetRegistry {
    /// Module widgets the current account may use (none until modules ship manifests).
    static func moduleWidgets(granted capabilities: Set<String>) -> [ModuleWidgetManifest] {
        declared.filter { $0.capability.map(capabilities.contains) ?? true }
    }
    static let declared: [ModuleWidgetManifest] = []
}

struct BoardStopwatchState: Codable, Equatable, Sendable {
    var started: Date?
    var elapsed: TimeInterval = 0
    var laps: [TimeInterval] = []
    func total(at date: Date) -> TimeInterval { elapsed + (started.map { date.timeIntervalSince($0) } ?? 0) }
}

/// Time in Modula as numbers, so the arithmetic is testable without a
/// clock or a view. An active interval is split at every midnight it
/// crosses: the old code banked the whole interval under the day it
/// ended, so an evening that ran past midnight moved yesterday's
/// minutes into today.
enum BoardScreenTime {
    /// The stored day key, unchanged from the first Board ("2026-12-14").
    static func dayKey(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return "\(c.year ?? 0)-\(c.month ?? 0)-\(c.day ?? 0)"
    }

    /// Seconds per day key for one active interval. Empty when the
    /// interval is empty or backwards (a clock change must not bank
    /// negative minutes).
    static func allocations(start: Date, end: Date, calendar: Calendar = .current) -> [String: TimeInterval] {
        guard end > start else { return [:] }
        var result: [String: TimeInterval] = [:]
        var cursor = start
        while cursor < end {
            let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: cursor)) ?? end
            let sliceEnd = min(end, midnight)
            guard sliceEnd > cursor else { break }
            result[dayKey(cursor, calendar: calendar), default: 0] += sliceEnd.timeIntervalSince(cursor)
            cursor = sliceEnd
        }
        return result
    }

    /// Consecutive recorded days ending today, or yesterday when today
    /// has not been recorded yet. Only days that were actually recorded
    /// count — nothing is inferred from a total.
    static func recordedStreak(days: Set<String>, today: Date, calendar: Calendar = .current) -> Int {
        var cursor = calendar.startOfDay(for: today)
        if !days.contains(dayKey(cursor, calendar: calendar)) {
            guard let yesterday = calendar.date(byAdding: .day, value: -1, to: cursor) else { return 0 }
            cursor = yesterday
        }
        var count = 0
        while days.contains(dayKey(cursor, calendar: calendar)) {
            count += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = previous
        }
        return count
    }

    /// The newest `limit` day keys. Keys are unpadded ("2026-9-3"), so
    /// they are ordered by their numbers, never as strings.
    static func trimmed(_ days: Set<String>, limit: Int) -> [String] {
        func numbers(_ key: String) -> [Int] { key.split(separator: "-").map { Int($0) ?? 0 } }
        return Array(days.sorted { numbers($0).lexicographicallyPrecedes(numbers($1)) }.suffix(limit))
    }

    /// The last seven days, oldest first, each true only when that day
    /// was recorded.
    static func recordedWeek(days: Set<String>, today: Date, calendar: Calendar = .current) -> [(date: Date, recorded: Bool)] {
        (0..<7).reversed().map { daysAgo in
            let date = calendar.date(byAdding: .day, value: -daysAgo, to: calendar.startOfDay(for: today)) ?? today
            return (date, days.contains(dayKey(date, calendar: calendar)))
        }
    }
}

/// Find 447: a private, shame-free long-range day grid over the real
/// per-day seconds BoardStore already banks (board.activity.<day>, split
/// at local midnight) and the days it recorded. Nothing new is collected,
/// nothing leaves this iPhone, and the account-change purge already
/// removes both key families. A blank day is only ever blank: it may be
/// rest, a day before Modula was installed, or a day before tracking
/// existed, so no copy here calls it a miss, a break or a loss, and no
/// streak is computed at all.
enum BoardDayHeatmap {
    struct Day: Equatable, Sendable {
        let date: Date
        let seconds: TimeInterval
        let recorded: Bool
        let isFuture: Bool
        var level: Int { BoardDayHeatmap.level(seconds: seconds, recorded: recorded) }
    }

    struct Month: Equatable, Sendable, Identifiable {
        let start: Date
        let activeDays: Int
        let minutes: Int
        var id: Date { start }
    }

    /// Fixed thresholds, never relative to the busiest day: a quiet week
    /// must not be redrawn darker or paler by what another week did, and
    /// a recorded day under a minute still counts as a day you were here.
    static func level(seconds: TimeInterval, recorded: Bool) -> Int {
        guard recorded || seconds > 0 else { return 0 }
        switch seconds {
        case ..<(5 * 60): return 1
        case ..<(15 * 60): return 2
        case ..<(30 * 60): return 3
        default: return 4
        }
    }

    /// Column-major weeks ending with the current week, aligned to the
    /// calendar's first weekday. Days after today are marked future and
    /// carry no seconds, whatever a clock change left in the store.
    static func weeks(count: Int, now: Date, calendar: Calendar,
                      recorded: Set<String>, seconds: (String) -> TimeInterval) -> [[Day]] {
        let count = max(1, count)
        let today = calendar.startOfDay(for: now)
        let offset = (calendar.component(.weekday, from: today) - calendar.firstWeekday + 7) % 7
        let thisWeek = calendar.date(byAdding: .day, value: -offset, to: today) ?? today
        let start = calendar.date(byAdding: .day, value: -7 * (count - 1), to: thisWeek) ?? thisWeek
        return (0..<count).map { week in
            (0..<7).map { weekday in
                let date = calendar.date(byAdding: .day, value: week * 7 + weekday, to: start) ?? start
                let future = date > today
                let key = BoardScreenTime.dayKey(date, calendar: calendar)
                return Day(date: date,
                           seconds: future ? 0 : max(0, seconds(key)),
                           recorded: !future && recorded.contains(key),
                           isFuture: future)
            }
        }
    }

    static func activeDays(_ days: [Day]) -> Int { days.filter { $0.level > 0 }.count }
    static func minutes(_ days: [Day]) -> Int { Int(days.reduce(0) { $0 + $1.seconds } / 60) }

    /// The settings sheet's fence, matching the tile's pause: the store
    /// is not acting-aware, so the months in words are the main
    /// account's days and are never shown while acting as another
    /// identity (a paused tile deliberately opens its settings, so
    /// this is the surface that would leak). Hide and Remove stay.
    static func monthsInWordsVisible(hidden: Bool, isActingAsNonPrimary: Bool) -> Bool {
        !hidden && !isActingAsNonPrimary
    }

    /// The grid in words, month by month: the text and VoiceOver
    /// equivalent, so colour is never the only way the days can be read.
    static func months(days: [Day], calendar: Calendar) -> [Month] {
        var order: [Date] = []
        var grouped: [Date: [Day]] = [:]
        for day in days where !day.isFuture {
            let parts = calendar.dateComponents([.year, .month], from: day.date)
            guard let start = calendar.date(from: parts) else { continue }
            if grouped[start] == nil { order.append(start) }
            grouped[start, default: []].append(day)
        }
        return order.sorted().map { start in
            let days = grouped[start] ?? []
            return Month(start: start, activeDays: activeDays(days), minutes: minutes(days))
        }
    }

    /// One neutral sentence for the tile and its VoiceOver label. No
    /// streak, no comparison, no goal.
    static func summary(days: [Day], weeks: Int) -> String {
        let active = activeDays(days)
        if active == 0 { return "No days recorded yet on this iPhone." }
        return "\(active) \(active == 1 ? "day" : "days") in modula in the last \(weeks) weeks, \(minutes(days)) minutes in all. Blank days are just blank."
    }
}

/// What a data-backed tile may honestly show. Unloaded is not empty and
/// failed is not zero: a tile that has not heard from the server yet
/// says so, instead of the old confident "0 unread chats".
enum BoardLoadPresentation: Equatable, Sendable {
    case loading, failed, empty, content

    static func resolve(loaded: Bool, failed: Bool, hasContent: Bool) -> BoardLoadPresentation {
        if hasContent { return .content }
        if failed { return .failed }
        return loaded ? .empty : .loading
    }
}

/// Persists the Board on this iPhone and tracks a light, local activity signal.
@MainActor @Observable
final class BoardStore {
    static let shared = BoardStore()
    private static let key = "board.layout.v1"
    private let defaults: UserDefaults
    private let calendar: Calendar
    private(set) var layout: BoardLayout
    /// The tile theme (wallpapers deleted, 2026-12-17): ambience now
    /// lives inside the tiles, from this one global set. Persisted
    /// under its own key so a saved layout is never rewritten by the
    /// migration; seeded once from the layout's wallpaper name.
    private(set) var tileTheme: BoardTileTheme

    init(defaults: UserDefaults = .standard, calendar: Calendar = .current) {
        self.defaults = defaults
        self.calendar = calendar
        if let data = defaults.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode(BoardLayout.self, from: data), !saved.pages.isEmpty {
            // Exactly as saved. The one-time Care/Drafts top-up that used
            // to run here is gone: a person's Board is theirs, and new
            // widgets are offered in the gallery, never inserted.
            layout = saved
        } else {
            layout = .default
        }
        if let rawTheme = defaults.string(forKey: Self.tileThemeKey),
           let stored = BoardTileTheme(rawValue: rawTheme) {
            tileTheme = stored
        } else if let data = defaults.data(forKey: Self.key),
                  let saved = try? JSONDecoder().decode(BoardLayout.self, from: data) {
            // First run after wallpapers were deleted: the saved
            // wallpaper name chooses the starting theme. The layout
            // above was loaded exactly as saved; nothing is rewritten.
            tileTheme = BoardTileTheme.migrated(fromWallpaper: saved.wallpaper)
        } else {
            tileTheme = .graphite
        }
        if let data = defaults.data(forKey: Self.stopwatchKey),
           let saved = try? JSONDecoder().decode([String: BoardStopwatchState].self, from: data) {
            stopwatches = saved
        }
    }

    private func save() {
        pendingSave?.cancel()
        pendingSave = nil
        if let data = try? JSONEncoder().encode(layout) { defaults.set(data, forKey: Self.key) }
    }

    /// Speed: a live drag reorders on every slot crossing, and each step used to JSON-encode the whole Board
    /// into UserDefaults on the main thread. Saves are now coalesced (one write ~0.35 s after the last change)
    /// and flushed when the app leaves the foreground, so nothing is lost.
    private var pendingSave: Task<Void, Never>?

    private func scheduleSave() {
        pendingSave?.cancel()
        pendingSave = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            self?.save()
        }
    }

    /// Writes any coalesced change now (background / scene phase changes, tests).
    func flush() {
        guard pendingSave != nil else { return }
        save()
    }

    func mutate(_ change: (inout BoardLayout) -> Void) {
        change(&layout)
        if layout.pages.isEmpty { layout.pages = [BoardPage(name: "Board", widgets: [])] }
        scheduleSave()
    }

    private static let tileThemeKey = "board.tileTheme.v1"

    /// Choose the tile theme. Immediate and persisted on its own: the
    /// layout is not touched, so no widget, page or setting moves.
    func setTileTheme(_ theme: BoardTileTheme) {
        tileTheme = theme
        defaults.set(theme.rawValue, forKey: Self.tileThemeKey)
    }

    func add(_ widget: BoardWidget, page: Int) {
        mutate { $0.pages[min(page, $0.pages.count - 1)].widgets.append(widget) }
    }

    func remove(_ id: String) {
        var removed: RemovedWidget?
        for page in layout.pages {
            if let j = page.widgets.firstIndex(where: { $0.id == id }) { removed = RemovedWidget(widget: page.widgets[j], pageID: page.id, index: j) }
        }
        mutate { layout in for i in layout.pages.indices { layout.pages[i].widgets.removeAll { $0.id == id } } }
        // Find 31: a removed Focus widget takes its Live Activity with it.
        FocusLiveActivityController.end(widgetID: id)
        lastRemoved = removed
    }

    // MARK: Undo remove (a removed widget, its page and slot, kept until the next removal or Undo)

    struct RemovedWidget: Equatable, Sendable {
        let widget: BoardWidget
        let pageID: String
        let index: Int
    }

    private(set) var lastRemoved: RemovedWidget?

    /// Puts the last removed widget back where it was (or on the first page if its page is gone).
    @discardableResult
    func undoRemove() -> Bool {
        guard let removed = lastRemoved else { return false }
        lastRemoved = nil
        guard widget(removed.widget.id) == nil else { return false }
        mutate { layout in
            if let p = layout.pages.firstIndex(where: { $0.id == removed.pageID }) {
                layout.pages[p].widgets.insert(removed.widget, at: min(max(removed.index, 0), layout.pages[p].widgets.count))
            } else if !layout.pages.isEmpty {
                layout.pages[0].widgets.append(removed.widget)
            } else {
                layout.pages = [BoardPage(name: "Board", widgets: [removed.widget])]
            }
        }
        return true
    }

    func clearUndo() { lastRemoved = nil }

    func update(_ widget: BoardWidget) {
        mutate { layout in
            for i in layout.pages.indices {
                if let j = layout.pages[i].widgets.firstIndex(where: { $0.id == widget.id }) { layout.pages[i].widgets[j] = widget }
            }
        }
    }

    /// Moves `id` to just before `target` (same or another page).
    func move(_ id: String, before target: String) {
        guard id != target else { return }
        mutate { layout in
            var moving: BoardWidget?
            for i in layout.pages.indices {
                if let j = layout.pages[i].widgets.firstIndex(where: { $0.id == id }) { moving = layout.pages[i].widgets.remove(at: j) }
            }
            guard let moving else { return }
            for i in layout.pages.indices {
                if let j = layout.pages[i].widgets.firstIndex(where: { $0.id == target }) {
                    layout.pages[i].widgets.insert(moving, at: j)
                    return
                }
            }
            // Robustness: never index an empty page list (mutate() re-adds a page afterwards).
            if layout.pages.isEmpty { layout.pages = [BoardPage(name: "Board", widgets: [])] }
            layout.pages[0].widgets.append(moving)
        }
    }

    /// Live reorder while dragging on one page: `id` takes `target`'s place (iOS semantics).
    func reorder(_ id: String, onto target: String, page pageID: String) {
        guard id != target else { return }
        mutate { layout in
            guard let p = layout.pages.firstIndex(where: { $0.id == pageID }),
                  let from = layout.pages[p].widgets.firstIndex(where: { $0.id == id }),
                  let to = layout.pages[p].widgets.firstIndex(where: { $0.id == target }) else { return }
            let moving = layout.pages[p].widgets.remove(at: from)
            layout.pages[p].widgets.insert(moving, at: min(to, layout.pages[p].widgets.count))
        }
    }

    func widget(_ id: String) -> BoardWidget? {
        layout.pages.lazy.flatMap(\.widgets).first { $0.id == id }
    }

    func reset() {
        // Find 31: Board reset (and the account-change purge, which resets
        // the Board first) ends every Focus Live Activity.
        FocusLiveActivityController.endAll()
        // The in-memory leftovers go too, or they outlive the reset and
        // the account purge alike: stopwatches for widgets that no longer
        // exist (which the next stopwatch write would persist again), the
        // Undo slot holding a removed widget's words, and the open
        // screen-time interval, whose minutes belong to whoever was here
        // before. The interval is dropped, never banked.
        stopwatches = [:]
        defaults.removeObject(forKey: Self.stopwatchKey)
        lastRemoved = nil
        checkpointTask?.cancel()
        checkpointTask = nil
        activeSince = nil
        mutate { $0 = .default }
    }

    /// Undo for Delete Page / Reset Board: puts a whole earlier layout back.
    func restore(_ snapshot: BoardLayout) { mutate { $0 = snapshot } }

    // MARK: Stopwatches (model state, so edit mode / page swipes / relaunch don't reset them)

    private static let stopwatchKey = "board.stopwatch.v1"
    private(set) var stopwatches: [String: BoardStopwatchState] = [:]

    func stopwatch(_ id: String) -> BoardStopwatchState { stopwatches[id] ?? BoardStopwatchState() }

    func setStopwatch(_ id: String, _ state: BoardStopwatchState) {
        stopwatches[id] = state
        // Drop state for widgets that no longer exist.
        let live = Set(layout.pages.flatMap(\.widgets).map(\.id))
        stopwatches = stopwatches.filter { entry in
            let base = entry.key.hasPrefix("focus.") ? String(entry.key.dropFirst(6)) : entry.key
            return live.contains(base) || entry.key == id
        }
        if let data = try? JSONEncoder().encode(stopwatches) { defaults.set(data, forKey: Self.stopwatchKey) }
    }

    // MARK: Time in Modula and the day streak
    //
    // Driven by the app's scene phase (`AppEnvironment.handleScenePhase`,
    // plus once at launch), never by the Board being on screen. The old
    // tracking lived in `BoardView`: leaving the Board left no store
    // listening, coming back reset the open interval, and backgrounding
    // from anywhere else banked nothing — which is how a day in the app
    // read "0 min" in Andrei's video.

    private(set) var activeSince: Date?
    @ObservationIgnored private var checkpointTask: Task<Void, Never>?

    /// Idempotent: a second "active" (launch, then the scene phase) must
    /// not restart the interval and lose the minutes already open.
    func appBecameActive(now: Date = Date()) {
        recordDay(now)
        guard activeSince == nil else { return }
        activeSince = now
        checkpointTask?.cancel()
        checkpointTask = Task { @MainActor [weak self] in
            // Bank once a minute while active, so a kill, a crash or a
            // flat battery loses at most a minute, and midnight is
            // recorded even when the app never leaves the foreground.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                guard !Task.isCancelled, let self, self.activeSince != nil else { return }
                self.checkpoint()
            }
        }
    }

    func appResigned(now: Date = Date()) {
        flush()
        checkpointTask?.cancel()
        checkpointTask = nil
        bank(until: now)
        activeSince = nil
    }

    /// Banks the open interval and opens a fresh one at `now`.
    func checkpoint(now: Date = Date()) {
        guard activeSince != nil else { return }
        bank(until: now)
        activeSince = now
        recordDay(now)
    }

    private func bank(until now: Date) {
        guard let since = activeSince else { return }
        for (day, seconds) in BoardScreenTime.allocations(start: since, end: now, calendar: calendar) {
            let key = "board.activity.\(day)"
            defaults.set(defaults.double(forKey: key) + seconds, forKey: key)
        }
    }

    /// Records today as a day Modula was opened, and keeps the legacy
    /// count/last pair moving so a streak built before days were recorded
    /// is not thrown away. The weekday strip reads the recorded days
    /// only; the count alone never lights a weekday.
    private func recordDay(_ now: Date) {
        let today = BoardScreenTime.dayKey(now, calendar: calendar)
        var days = recordedDays
        if days.insert(today).inserted {
            // Bounded: two years of day keys is plenty for a streak and
            // a week strip.
            defaults.set(BoardScreenTime.trimmed(days, limit: 730), forKey: Self.recordedDaysKey)
        }
        let last = defaults.string(forKey: "board.streak.last")
        if last != today {
            let yesterday = calendar.date(byAdding: .day, value: -1, to: now)
                .map { BoardScreenTime.dayKey($0, calendar: calendar) }
            let count = last == yesterday ? defaults.integer(forKey: "board.streak.count") + 1 : 1
            defaults.set(count, forKey: "board.streak.count")
            defaults.set(today, forKey: "board.streak.last")
        }
    }

    private static let recordedDaysKey = "board.streak.days.v1"

    var recordedDays: Set<String> { Set(defaults.stringArray(forKey: Self.recordedDaysKey) ?? []) }

    func minutesToday(now: Date = Date()) -> Int { minutes(daysAgo: 0, now: now) }

    func minutes(daysAgo: Int, now: Date = Date()) -> Int {
        let day = calendar.date(byAdding: .day, value: -daysAgo, to: now) ?? now
        let key = BoardScreenTime.dayKey(day, calendar: calendar)
        let stored = defaults.double(forKey: "board.activity.\(key)")
        let live = activeSince.map {
            BoardScreenTime.allocations(start: $0, end: now, calendar: calendar)[key] ?? 0
        } ?? 0
        return Int((stored + live) / 60)
    }

    /// Find 447: the day grid's real aggregates -- the banked per-day
    /// seconds plus the still-open interval, so today is true now, not
    /// at the next checkpoint. Local days in the store's own calendar,
    /// the same rules the banking used.
    func dayHeatmap(weeks: Int, now: Date = Date()) -> [[BoardDayHeatmap.Day]] {
        let live = activeSince.map {
            BoardScreenTime.allocations(start: $0, end: now, calendar: calendar)
        } ?? [:]
        return BoardDayHeatmap.weeks(count: weeks, now: now, calendar: calendar,
                                     recorded: recordedDays) { key in
            defaults.double(forKey: "board.activity.\(key)") + (live[key] ?? 0)
        }
    }

    /// Days in a row, from the recorded days when there are any beyond
    /// the legacy count's reach, else the legacy count itself. Zero when
    /// nothing was ever recorded — never a flattering 1.
    func streakCount(now: Date = Date()) -> Int {
        max(BoardScreenTime.recordedStreak(days: recordedDays, today: now, calendar: calendar),
            legacyStreak(now: now))
    }

    var streak: Int { streakCount() }

    /// The pre-recorded-days count, only while it is still current: its
    /// last day must be today or yesterday, or the run is over.
    private func legacyStreak(now: Date) -> Int {
        guard let last = defaults.string(forKey: "board.streak.last") else { return 0 }
        let today = BoardScreenTime.dayKey(now, calendar: calendar)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: now)
            .map { BoardScreenTime.dayKey($0, calendar: calendar) }
        guard last == today || last == yesterday else { return 0 }
        return defaults.integer(forKey: "board.streak.count")
    }
}

/// Greedy packer for the 4-column grid: each widget takes the first free slot (row-major).
enum BoardGridPacker {
    struct Slot: Equatable { let x: Int; let y: Int; let w: Int; let h: Int }

    /// Speed: every Board render (and every frame of an edit-mode drag) re-packed every page, inserting
    /// `[Int]` arrays into a Set per occupied cell. The packing only depends on widget order and sizes, so it's
    /// memoised on exactly that (one entry per page id/order/size signature, small bounded cache).
    nonisolated(unsafe) private static var memo: [[String]: (slots: [String: Slot], rows: Int)] = [:]
    static func packCached(_ widgets: [BoardWidget], columns: Int = 4) -> (slots: [String: Slot], rows: Int) {
        let key = widgets.map { "\($0.id):\($0.size.span.0)x\($0.size.span.1)" } + ["c\(columns)"]
        if let hit = memo[key] { return hit }
        let result = ModulaSignpost.measure("BoardPack") { pack(widgets, columns: columns) }
        if memo.count > 24 { memo.removeAll() }
        memo[key] = result
        return result
    }

    /// Occupancy is one bitmask per row (no `Set<[Int]>` heap allocations per cell). A widget wider than the
    /// grid is clamped to the grid width instead of trapping on an empty `0...(columns - w)` range.
    static func pack(_ widgets: [BoardWidget], columns: Int = 4) -> (slots: [String: Slot], rows: Int) {
        let columns = min(max(columns, 1), 63)
        var occupied: [UInt64] = []
        var slots: [String: Slot] = [:]
        slots.reserveCapacity(widgets.count)
        var rows = 0
        for widget in widgets {
            let w = min(max(widget.size.span.0, 1), columns)
            let h = max(widget.size.span.1, 1)
            let rowMask: UInt64 = (UInt64(1) << UInt64(w)) - 1
            var y = 0
            search: while true {
                if occupied.count < y + h { occupied.append(contentsOf: repeatElement(0, count: y + h - occupied.count)) }
                for x in 0...(columns - w) {
                    let mask = rowMask << UInt64(x)
                    var free = true
                    for dy in 0..<h where occupied[y + dy] & mask != 0 { free = false; break }
                    guard free else { continue }
                    for dy in 0..<h { occupied[y + dy] |= mask }
                    slots[widget.id] = Slot(x: x, y: y, w: w, h: h)
                    rows = max(rows, y + h)
                    break search
                }
                y += 1
            }
        }
        return (slots, rows)
    }
}

// MARK: Board widget rendering
//
// Every face is laid out on a fixed design canvas (iOS-like point sizes) and scaled to the
// tile, so the grid, the gallery preview, the settings preview and Home's rail all show the
// same layout with nothing clipped. Faces read AppEnvironment as optional: a face rendered
// outside the shell (previews, drag lifts) must never trap on a missing environment object.

enum BoardMetrics {
    static let unit: CGFloat = 80
    static let gap: CGFloat = 14
    static let padding: CGFloat = 16
    static let radius: CGFloat = 22

    static func canvas(_ size: BoardWidgetSize) -> CGSize {
        let (w, h) = size.span
        let width = CGFloat(w) * unit + CGFloat(w - 1) * gap
        let height = CGFloat(h) * unit + CGFloat(h - 1) * gap
        return CGSize(width: width, height: height)
    }
}

/// The Board grid as numbers. The whole design canvas scales to the
/// available width — unit and gap together — so every slot has exactly
/// its canvas aspect on every phone. The old grid derived the cell from
/// the width, kept a fixed gap and then added half the label room to
/// every row, so a pill designed 362x80 was fitted into a taller slot
/// and shrank to about 317 of its 366 points, and no slot quite matched
/// the face inside it. Labels no longer take grid room at all: the chip
/// straddles the tile's bottom edge, half in the gap.
struct BoardGridGeometry: Equatable, Sendable {
    let availableWidth: CGFloat
    let scale: CGFloat
    var cell: CGFloat { BoardMetrics.unit * scale }
    var gap: CGFloat { BoardMetrics.gap * scale }

    init(containerWidth: CGFloat, inset: CGFloat = ModulaLayout.contentInset) {
        availableWidth = max(1, containerWidth - inset * 2)
        // A full row is the medium canvas: four units and three gaps.
        scale = availableWidth / BoardMetrics.canvas(.medium).width
    }

    func frame(_ slot: BoardGridPacker.Slot) -> CGRect {
        CGRect(x: CGFloat(slot.x) * (cell + gap),
               y: CGFloat(slot.y) * (cell + gap),
               width: CGFloat(slot.w) * cell + CGFloat(slot.w - 1) * gap,
               height: CGFloat(slot.h) * cell + CGFloat(slot.h - 1) * gap)
    }

    func frames(_ slots: [String: BoardGridPacker.Slot]) -> [String: CGRect] {
        slots.mapValues(frame)
    }

    /// Where the next small widget would land, for edit mode's dashed
    /// Add Widget slot on a sparse page. Pure packing of a throwaway
    /// widget: nothing is stored, nothing is stretched or auto-added,
    /// and the slot simply goes away when editing ends.
    func nextSlot(after widgets: [BoardWidget]) -> (frame: CGRect, rows: Int)? {
        var probeID = "board.addSlot"
        while widgets.contains(where: { $0.id == probeID }) { probeID += "." }
        var probe = BoardWidget(kind: .clock, size: .small)
        probe.id = probeID
        let packed = BoardGridPacker.pack(widgets + [probe])
        guard let slot = packed.slots[probeID] else { return nil }
        return (frame(slot), packed.rows)
    }

    /// Height of `rows` rows, with no trailing gap.
    func contentHeight(rows: Int) -> CGFloat {
        rows <= 0 ? 0 : CGFloat(rows) * cell + CGFloat(rows - 1) * gap
    }
}

/// How a widget preview fits its stage: the design canvas scaled down to
/// the stage, never up and never stretched, so the gallery, the settings
/// sheet and the Board all show the same aspect.
enum BoardPreviewGeometry {
    static func fitted(_ size: BoardWidgetSize, availableWidth: CGFloat, maximumHeight: CGFloat) -> CGSize {
        let canvas = BoardMetrics.canvas(size)
        let scale = max(0.05, min(1, availableWidth / canvas.width, maximumHeight / canvas.height))
        return CGSize(width: canvas.width * scale, height: canvas.height * scale)
    }
}

/// Plain-glass backing over a wallpaper. Dark glass is smoked a little;
/// light glass is lifted with pale white, which the forced-dark Board
/// never needed and the light Board cannot read without.
enum BoardGlassStyle {
    static let darkBackingOpacity = 0.18
    static let lightBackingOpacity = 0.28
    static let hairlineOpacity = 0.14
}

/// Edit-mode jiggle as numbers. The old rock was a 0.28 s period at
/// 30 fps — about eight frames a swing, so it read as a violent blur —
/// with vertical drift, the label, shadow and shimmer all rotating, and
/// no fade-out at all. This is a 0.40 s period, no drift, amplitudes
/// chosen so no corner travels much past a point, and a smoothstep
/// envelope in and out.
enum BoardJiggleMath {
    static let period = 0.40
    static let envelopeDuration = 0.16
    static let framesPerSecond = 60.0

    /// Degrees. Larger tiles rock less, so corner travel stays near
    /// 1.0-1.3 pt on the design canvas for every size.
    static func amplitude(_ size: BoardWidgetSize) -> Double {
        switch size {
        case .small, .circle: 0.55
        case .medium, .pill: 0.35
        case .tall: 0.30
        case .large: 0.25
        case .extraLarge: 0.20
        }
    }

    /// A per-widget phase, so neighbours never move in lockstep.
    static func phase(seed: String) -> Double {
        Double(seed.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) % 997 }) / 997 * 2 * .pi
    }

    static func smoothstep(_ x: Double) -> Double {
        let t = min(1, max(0, x))
        return t * t * (3 - 2 * t)
    }

    /// 0 at rest, 1 while editing. `elapsed` is seconds since the jiggle
    /// started; `stoppedAt`, when set, is the elapsed time it was told to
    /// stop, and the envelope fades from wherever it had reached.
    static func envelope(elapsed: Double, stoppedAt: Double? = nil) -> Double {
        let risen = smoothstep(elapsed / envelopeDuration)
        guard let stoppedAt else { return risen }
        let atStop = smoothstep(stoppedAt / envelopeDuration)
        return atStop * (1 - smoothstep((elapsed - stoppedAt) / envelopeDuration))
    }

    static func angle(size: BoardWidgetSize, seed: String, elapsed: Double,
                      stoppedAt: Double? = nil, reduceMotion: Bool = false) -> Double {
        guard !reduceMotion, elapsed >= 0 else { return 0 }
        let swing = sin(elapsed * 2 * .pi / period + phase(seed: seed))
        return amplitude(size) * swing * envelope(elapsed: elapsed, stoppedAt: stoppedAt)
    }

    /// How far the furthest corner of the design canvas travels, in points.
    static func cornerTravel(_ size: BoardWidgetSize) -> Double {
        let canvas = BoardMetrics.canvas(size)
        let radius = (Double(canvas.width) * Double(canvas.width)
                      + Double(canvas.height) * Double(canvas.height)).squareRoot() / 2
        return radius * sin(amplitude(size) * .pi / 180)
    }
}

/// Layout family for a size: what each face designs for.
enum BoardFamily {
    case inline, round, square, wide, big, tall
    init(_ size: BoardWidgetSize) {
        switch size {
        case .pill: self = .inline
        case .circle: self = .round
        case .small: self = .square
        case .medium: self = .wide
        case .large, .extraLarge: self = .big
        case .tall: self = .tall
        }
    }
}

/// Tile outline: continuous rounded rect, circle or capsule.
struct BoardTileShape: Shape {
    let size: BoardWidgetSize
    var radius: CGFloat = BoardMetrics.radius

    func path(in rect: CGRect) -> Path {
        switch size {
        case .circle: Circle().path(in: rect)
        case .pill: Capsule(style: .continuous).path(in: rect)
        default: RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: rect)
        }
    }
}

/// The glass tile around a face. Lays the face out on its design canvas and scales it to fit.
struct BoardWidgetChrome<Content: View>: View {
    let size: BoardWidgetSize
    var tint: String = "glass"
    /// The kind's quiet tone (overhaul design foundation). Neutral —
    /// Stories, deliberately — draws nothing.
    var tone: BoardTone = .neutral
    /// The tile's own seed for the tile-theme ambience (its widget
    /// kind, or a section name on Home): neighbours angle differently.
    var ambienceSeed: String? = nil
    /// Off while editing: a travelling shimmer on a rocking tile is blur.
    var showsShimmer = true
    @ViewBuilder var content: Content
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geo in
            let canvas = BoardMetrics.canvas(size)
            let scale = max(0.05, min(geo.size.width / canvas.width, geo.size.height / canvas.height))
            let fitted = CGSize(width: canvas.width * scale, height: canvas.height * scale)
            let shape = BoardTileShape(size: size, radius: BoardMetrics.radius * scale)
            content
                .frame(width: canvas.width, height: canvas.height)
                .scaleEffect(scale)
                .frame(width: fitted.width, height: fitted.height)
                // The tint is the only thing a style change animates:
                // animating the whole widget ghosted the face through
                // its own geometry.
                // 2026-12-17 overhaul: the kind's quiet tone sits over
                // the glass, under the face — ambience in the tile
                // itself, not a wallpaper behind the Board. Only the
                // default glass tint takes it; a colour someone picked
                // for this widget stays exactly that colour.
                .background {
                    if tint == "glass", tone != .neutral {
                        tone.gradient(colorScheme: scheme)
                    }
                }
                .background {
                    // The tile carries its own ambience now (wallpapers
                    // deleted): a whisper of the global tile theme,
                    // angled by this tile's seed, under the tint.
                    if let ambienceSeed {
                        BoardTileAmbienceView(theme: BoardStore.shared.tileTheme, seed: ambienceSeed)
                    }
                    BoardTint.selected(tint).fill
                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: tint)
                }
                // Plain glass over a wallpaper: smoked in the dark,
                // lifted with pale white in the light, with a soft top
                // sheen either way, so faces read over bright patches.
                .background {
                    if BoardTint.selected(tint) == .glass {
                        ZStack {
                            scheme == .dark
                                ? Color.black.opacity(BoardGlassStyle.darkBackingOpacity)
                                : Color.white.opacity(BoardGlassStyle.lightBackingOpacity)
                            LinearGradient(colors: [Color.white.opacity(scheme == .dark ? 0.10 : 0.18), .clear],
                                           startPoint: .top, endPoint: .center)
                        }
                    }
                }
                .clipShape(shape)
                .modulaGlass(in: shape, interactive: false)
                .overlay(shape.boardHairline(Color.primary.opacity(BoardGlassStyle.hairlineOpacity), lineWidth: 0.7))
                // Round 8: light travelling round the glass edge (moves at Full only; a still highlight otherwise).
                .modifier(BoardChromeShimmer(shape: shape, shows: showsShimmer))
                .contentShape(shape)
                .position(x: geo.size.width / 2, y: geo.size.height / 2)
        }
    }
}

private extension Shape {
    func boardHairline(_ color: Color, lineWidth: CGFloat) -> some View {
        stroke(color, lineWidth: lineWidth).padding(lineWidth / 2)
    }
}

private struct BoardChromeShimmer: ViewModifier {
    let shape: BoardTileShape
    let shows: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if shows {
            content.modulaGlassShimmer(shape, tint: .white.opacity(0.9), lineWidth: 1, movesOnlyAtFull: true)
        } else {
            content
        }
    }
}

/// One widget preview, shared by the gallery and the settings sheet.
/// The stage is clipped and its height is the only thing a size change
/// animates: the new face arrives at its final geometry under a new
/// identity and fades in, the old one leaves at once, and nothing inside
/// interpolates. Two springs interpolating one face whose structure had
/// already changed was the ghost in Andrei's video.
struct BoardWidgetPreview: View {
    let widget: BoardWidget
    var maximumHeight: CGFloat = 340
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var availableWidth: CGFloat = 320

    var body: some View {
        let fitted = BoardPreviewGeometry.fitted(widget.size, availableWidth: availableWidth,
                                                  maximumHeight: maximumHeight)
        ZStack {
            BoardWidgetChrome(size: widget.size, tint: widget.setting("tint", "glass"), tone: BoardTone(kind: widget.kind), ambienceSeed: widget.kind.rawValue) {
                BoardWidgetView(widget: widget)
            }
            .frame(width: fitted.width, height: fitted.height)
            .animation(nil, value: widget.size)
            .id(widget.size)
            .transition(.asymmetric(insertion: .opacity, removal: .identity))
        }
        .frame(maxWidth: .infinity)
        .frame(height: fitted.height)
        .clipped()
        // A preview is a still: faces are told, so their live timelines
        // idle instead of ticking under the gallery.
        .environment(\.boardInPreview, true)
        .allowsHitTesting(false)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
            if width > 1, abs(width - availableWidth) > 0.5 { availableWidth = width }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.28), value: widget.size)
    }
}

/// Small caps-style header used by every face.
struct BoardFaceHeader: View {
    let title: String
    let symbol: String
    var trailing: String? = nil

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: symbol).font(BoardText.headerSymbol)
            // Round 40: wraps onto a second line instead of shrinking or cutting off.
            Text(title).font(BoardText.header).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            if let trailing {
                Text(trailing).font(BoardText.header).foregroundStyle(.secondary).monospacedDigit()
            }
        }
        .foregroundStyle(.secondary)
    }
}

/// The honest in-between states every data-backed tile shares: still
/// loading, could not load, nothing there, or paused. One face, so no
/// widget invents its own way of saying "I do not know yet".
struct BoardStatusFace: View {
    let size: BoardWidgetSize
    let title: String
    let symbol: String
    let message: String
    var isLoading = false

    var body: some View {
        Group {
            switch BoardFamily(size) {
            case .inline:
                HStack(spacing: 10) {
                    Image(systemName: symbol).font(.system(size: 18, weight: .semibold)).foregroundStyle(.secondary)
                    Text(title).font(.system(size: 16, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
                    Spacer(minLength: 4)
                    if isLoading { ProgressView().controlSize(.small) }
                    Text(message).font(.system(size: 14, weight: .medium)).foregroundStyle(.secondary)
                        .lineLimit(1).minimumScaleFactor(0.6)
                }
                .padding(.horizontal, 24)
            case .round:
                VStack(spacing: 6) {
                    if isLoading { ProgressView() } else {
                        Image(systemName: symbol).font(.system(size: 24, weight: .semibold)).foregroundStyle(.secondary)
                    }
                    Text(message).font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center).minimumScaleFactor(0.6)
                }
                .padding(28)
            default:
                VStack(alignment: .leading, spacing: 10) {
                    BoardFaceHeader(title: title, symbol: symbol)
                    Spacer(minLength: 0)
                    if isLoading { ProgressView() }
                    Text(message)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .minimumScaleFactor(0.7)
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .padding(BoardMetrics.padding)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title). \(message)")
    }
}

/// One widget's face.
struct BoardWidgetView: View {
    let widget: BoardWidget
    var kind: BoardWidgetKind? = nil
    @Environment(AppEnvironment.self) private var app: AppEnvironment?

    private var shownKind: BoardWidgetKind { kind ?? widget.kind }
    private var size: BoardWidgetSize { widget.size }
    private var family: BoardFamily { BoardFamily(size) }

    var body: some View {
        Group {
            if shownKind.pausesWhileActing, app?.actingActor.isActingAsNonPrimary == true {
                // The stores behind these tiles are not acting-aware, so
                // showing them would show the main account's private data
                // under another identity's name. Paused, and said plainly.
                BoardStatusFace(size: size, title: shownKind.title, symbol: "pause.circle",
                                message: "Paused while you're acting as another identity.")
            } else {
            switch shownKind {
            case .clock: BoardClockFace(style: widget.setting("style", "analog"), size: size, showsSeconds: widget.setting("seconds", "on") == "on")
            case .worldClock: BoardWorldClock(size: size, zones: widget.setting("zones", "Europe/London,America/New_York,Asia/Tokyo"))
            case .activity: BoardActivityFace(size: size, goal: Int(widget.setting("goal", "30")) ?? 30)
            case .today: BoardTodayFace(size: size)
            case .notes: BoardNotesFace(size: size, text: widget.setting("text", ""))
            case .battery: BoardBatteryFace(size: size)
            case .moliboo: BoardMolibooFace(size: size)
            case .messages: BoardMessagesFace(size: size)
            case .streak: BoardStreakFace(size: size)
            case .quickActions: BoardQuickActions(size: size)
            case .modules: BoardModulesFace(size: size)
            case .countdown: BoardCountdownFace(size: size, title: widget.setting("title", ""), target: widget.setting("date", ""))
            case .stopwatch: BoardStopwatchFace(size: size, widgetID: widget.id)
            case .callsFavourites: BoardFavouritesFace(size: size)
            case .connectNumber: BoardGatedFace(kind: shownKind, size: size)
            case .focus: BoardFocusFace(size: size, widgetID: widget.id, minutes: BoardFocusLength.minutes(stored: widget.setting("minutes", "25")))
            case .decide: BoardDecideFace(size: size, mode: widget.setting("mode", "coin"))
            case .quote: BoardQuoteFace(size: size)
            case .breathe: BoardBreatheFace(size: size)
            case .water: BoardWaterFace(size: size, widgetID: widget.id, goal: Int(widget.setting("goal", "8")) ?? 8)
            case .yearProgress: BoardYearFace(size: size)
            case .habit: BoardHabitFace(size: size, widgetID: widget.id, title: widget.setting("title", "Read 10 pages"))
            case .calculator: BoardCalculatorFace(size: size)
            case .converter: BoardConverterFace(size: size, category: widget.setting("category", "length"), widgetID: widget.id)
            case .photoFrame: BoardPhotoFrameFace(size: size, widgetID: widget.id)
            case .molibooCare: BoardMolibooCareFace(size: size)
            case .drafts: BoardDraftsFace(size: size)
            case .trending: BoardTrendingFace(size: size)
            case .mood: BoardMoodFace(size: size)
            case .tally: BoardTallyFace(size: size, widgetID: widget.id, title: widget.setting("title", "Tally"))
            case .sticky: BoardStickyFace(size: size, widgetID: widget.id, text: widget.setting("text", ""),
                                          paper: BoardStickyPaper(rawValue: widget.setting("paper", "lemon")) ?? .lemon)
            case .nextEvent: BoardNextEventFace(size: size)
            case .dice: BoardDiceFace(size: size)
            case .moonPhase: BoardMoonFace(size: size)
            case .month: BoardMonthFace(size: size)
            case .weekend: BoardWeekendFace(size: size)
            case .checklist: BoardChecklistFace(size: size, widgetID: widget.id, itemsSetting: widget.setting("items", ""),
                                                daily: widget.setting("daily", "1") == "1")
            case .dayLeft: BoardDayLeftFace(size: size, startHour: Int(widget.setting("start", "7")) ?? 7,
                                            endHour: Int(widget.setting("end", "23")) ?? 23)
            case .weekNumber: BoardWeekFace(size: size)
            case .daysSince: BoardSinceFace(size: size, title: widget.setting("title", "Since"), start: widget.setting("date", ""))
            case .photos: BoardMemoriesFace(size: size)
            case .nowPlaying: BoardNowPlayingFace(size: size)
            case .weather: BoardGatedFace(kind: shownKind, size: size)
            case .notifications: BoardNotificationsFace(size: size)
            case .inMail: BoardInMailFace(size: size)
            case .scheduled: BoardScheduledFace(size: size)
            case .recents: BoardRecentsFace(size: size)
            case .stories: BoardStoriesFace(size: size)
            case .dayHeatmap: BoardDayHeatmapFace(size: size, hidden: widget.setting("hidden", "0") == "1")
            case .greeting: BoardGreetingFace(size: size)
            case .composer: BoardComposerFace(size: size)
            case .connect: BoardConnectFace(size: size)
            case .reels: BoardReelsFace(size: size)
            }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Big number + caption, shared by streak / modules / unread at compact sizes.
struct BoardMetricFace: View {
    let size: BoardWidgetSize
    let value: String
    let label: String
    let symbol: String
    var tint: Color = .primary

    var body: some View {
        switch BoardFamily(size) {
        case .inline:
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.system(size: 20, weight: .semibold)).foregroundStyle(tint)
                Text(value).font(.system(size: 28, weight: .bold, design: .rounded)).monospacedDigit().contentTransition(.numericText())
                Text(label).font(.system(size: 15, weight: .medium)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 24)
        case .round:
            VStack(spacing: 2) {
                Image(systemName: symbol).font(.system(size: 22, weight: .semibold)).foregroundStyle(tint)
                Text(value).font(.system(size: 48, weight: .bold, design: .rounded)).monospacedDigit().contentTransition(.numericText())
                    .minimumScaleFactor(0.5).lineLimit(1)
                Text(label).font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
            }
            .padding(24)
        default:
            VStack(alignment: .leading, spacing: 2) {
                Image(systemName: symbol).font(.system(size: 22, weight: .semibold)).foregroundStyle(tint)
                Spacer(minLength: 0)
                Text(value).font(.system(size: 52, weight: .bold, design: .rounded)).monospacedDigit().contentTransition(.numericText())
                    .minimumScaleFactor(0.5).lineLimit(1)
                Text(label).font(.system(size: 15, weight: .semibold)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .padding(BoardMetrics.padding)
        }
    }
}

// MARK: Clock

struct BoardClockFace: View {
    let style: String
    let size: BoardWidgetSize
    var showsSeconds = true
    /// Round 29 speed: no per-second ticks while the app isn't active.
    @Environment(\.scenePhase) private var scenePhase
    /// A gallery/settings preview is a still: no per-second redraw there.
    @Environment(\.boardInPreview) private var inPreview
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // Reduce Motion gets no ticking second hand and no per-second
        // Canvas redraw of sixty tick marks on the Home scroll path.
        TimelineView(.periodic(from: .now, by: showsSeconds && !reduceMotion && scenePhase == .active && !inPreview ? 1 : 30)) { ctx in
            let now = ctx.date
            Group {
            switch BoardFamily(size) {
            case .inline:
                HStack(spacing: 12) {
                    BoardAnalogClock(date: now, showsSeconds: false).frame(width: 52, height: 52)
                    Text(now, format: .dateTime.hour().minute()).font(.system(size: 30, weight: .semibold, design: .rounded)).monospacedDigit()
                    Spacer(minLength: 0)
                    Text(now, format: .dateTime.weekday(.abbreviated).day()).font(.system(size: 15, weight: .semibold)).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 16)
            case .wide:
                HStack(spacing: 18) {
                    BoardAnalogClock(date: now, showsSeconds: showsSeconds && !reduceMotion).frame(width: 142, height: 142)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(now, format: .dateTime.weekday(.wide)).font(.system(size: 15, weight: .semibold)).foregroundStyle(.secondary)
                        Text(now, format: .dateTime.hour().minute()).font(.system(size: 44, weight: .semibold, design: .rounded)).monospacedDigit()
                            .minimumScaleFactor(0.6).lineLimit(1)
                        Text(now, format: .dateTime.day().month(.wide)).font(.system(size: 15, weight: .medium)).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(BoardMetrics.padding)
            default:
                if style == "digital" {
                    VStack(spacing: 2) {
                        Text(now, format: .dateTime.weekday(.wide)).font(.system(size: 15, weight: .semibold)).foregroundStyle(.secondary)
                        Text(now, format: .dateTime.hour().minute()).font(.system(size: size == .small || size == .circle ? 46 : 86, weight: .semibold, design: .rounded))
                            .monospacedDigit().minimumScaleFactor(0.5).lineLimit(1)
                        if showsSeconds && !reduceMotion {
                            Text(now, format: .dateTime.second(.twoDigits)).font(.system(size: 15, weight: .semibold, design: .rounded))
                                .monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                    .padding(BoardMetrics.padding)
                } else {
                    BoardAnalogClock(date: now, showsSeconds: showsSeconds && !reduceMotion).padding(size == .circle ? 10 : 14)
                }
            }
            }
            // Inside the timeline: the label used to read Date() once,
            // outside it, so VoiceOver kept announcing the time the
            // widget first rendered.
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(Text(now, format: .dateTime.hour().minute()))
        }
    }
}

struct BoardAnalogClock: View {
    let date: Date
    var showsSeconds = true

    /// Speed: the sixty tick marks used to be rebuilt as sixty separate
    /// stroked paths on every redraw — once a second, per dial, with up
    /// to six dials on a World Clock. The ticks depend only on the
    /// dial's radius, so they are built once per radius (bucketed to
    /// half points) as two paths around the origin — hours and minutes
    /// stroke at different weights — and reused, translated into place.
    nonisolated(unsafe) private static var tickCache: [Int: (major: Path, minor: Path)] = [:]

    private static func ticks(radius r: CGFloat) -> (major: Path, minor: Path) {
        let key = Int(r * 2)
        if let cached = tickCache[key] { return cached }
        var major = Path()
        var minor = Path()
        for i in 0..<60 {
            let a = Double(i) / 60 * 2 * .pi
            let isHour = i % 5 == 0
            let inner = r * (isHour ? 0.80 : 0.88)
            let outer = r * 0.93
            let from = CGPoint(x: sin(a) * inner, y: -cos(a) * inner)
            let to = CGPoint(x: sin(a) * outer, y: -cos(a) * outer)
            if isHour { major.move(to: from); major.addLine(to: to) } else { minor.move(to: from); minor.addLine(to: to) }
        }
        let result = (major: major, minor: minor)
        tickCache[key] = result
        return result
    }

    var body: some View {
        Canvas { ctx, canvasSize in
            let r = min(canvasSize.width, canvasSize.height) / 2
            let c = CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
            // A cleaner face: the disc is a whisper, not a plate — a soft
            // fill and a hairline ring, so the dial sits in the tile's
            // tone instead of shouting over it.
            let disc = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
            ctx.fill(disc, with: .color(.white.opacity(0.92)))
            ctx.stroke(disc, with: .color(.black.opacity(0.08)), style: StrokeStyle(lineWidth: 1))
            let ticks = Self.ticks(radius: r)
            let shift = CGAffineTransform(translationX: c.x, y: c.y)
            ctx.stroke(ticks.major.applying(shift), with: .color(.black.opacity(0.85)), style: StrokeStyle(lineWidth: r * 0.032, lineCap: .round))
            ctx.stroke(ticks.minor.applying(shift), with: .color(.black.opacity(0.28)), style: StrokeStyle(lineWidth: r * 0.011, lineCap: .round))
            let cal = Calendar.current
            let comps = cal.dateComponents([.hour, .minute, .second, .nanosecond], from: date)
            let s = Double(comps.second ?? 0)
            let m = Double(comps.minute ?? 0) + s / 60
            let h = Double((comps.hour ?? 0) % 12) + m / 60
            func hand(_ fraction: Double, _ length: CGFloat, _ width: CGFloat, _ color: Color) {
                let a = fraction * 2 * .pi
                var p = Path()
                p.move(to: CGPoint(x: c.x - sin(a) * r * 0.08, y: c.y + cos(a) * r * 0.08))
                p.addLine(to: CGPoint(x: c.x + sin(a) * length, y: c.y - cos(a) * length))
                ctx.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: width, lineCap: .round))
            }
            hand(h / 12, r * 0.5, r * 0.065, .black)
            hand(m / 60, r * 0.74, r * 0.045, .black)
            if showsSeconds { hand(s / 60, r * 0.82, r * 0.016, .orange) }
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - r * 0.045, y: c.y - r * 0.045, width: r * 0.09, height: r * 0.09)), with: .color(.black))
            if showsSeconds {
                ctx.fill(Path(ellipseIn: CGRect(x: c.x - r * 0.02, y: c.y - r * 0.02, width: r * 0.04, height: r * 0.04)), with: .color(.orange))
            }
        }
        .aspectRatio(1, contentMode: .fit)
    }
}


struct BoardWorldClock: View {
    let size: BoardWidgetSize
    let zones: String

    /// Parsed once, when the face is made: the zones string used to be
    /// split and every identifier resolved again on every render pass.
    private let cities: [TimeZone]

    init(size: BoardWidgetSize, zones: String) {
        self.size = size
        self.zones = zones
        let ids = zones.split(separator: ",").map(String.init).compactMap(TimeZone.init(identifier:))
        cities = ids.isEmpty ? [TimeZone.current] : ids
    }

    static func city(_ tz: TimeZone) -> String {
        (tz.identifier.split(separator: "/").last.map(String.init) ?? tz.identifier).replacingOccurrences(of: "_", with: " ")
    }

    static func offset(_ tz: TimeZone, at date: Date) -> String {
        let diff = (tz.secondsFromGMT(for: date) - TimeZone.current.secondsFromGMT(for: date)) / 3600
        return diff == 0 ? "Local" : (diff > 0 ? "+\(diff)h" : "\(diff)h")
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { ctx in
            let now = ctx.date
            switch BoardFamily(size) {
            case .inline:
                HStack(spacing: 18) {
                    ForEach(cities.prefix(3), id: \.identifier) { tz in
                        VStack(alignment: .leading, spacing: 0) {
                            Text(Self.city(tz)).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).lineLimit(2)
                            Text(time(now, tz)).font(.system(size: 20, weight: .semibold, design: .rounded)).monospacedDigit()
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.horizontal, 24)
            case .wide:
                HStack(spacing: 10) {
                    ForEach(cities.prefix(4), id: \.identifier) { tz in
                        VStack(spacing: 6) {
                            BoardAnalogClock(date: shifted(now, tz), showsSeconds: false).frame(width: 64, height: 64)
                            Text(Self.city(tz)).font(.system(size: 13, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
                            Text(Self.offset(tz, at: now)).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .padding(BoardMetrics.padding)
            case .round, .square:
                VStack(alignment: .leading, spacing: 8) {
                    BoardFaceHeader(title: "World", symbol: "globe")
                    ForEach(cities.prefix(size == .circle ? 2 : 3), id: \.identifier) { tz in
                        HStack {
                            Text(Self.city(tz)).font(.system(size: 14, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
                            Spacer(minLength: 4)
                            Text(time(now, tz)).font(.system(size: 16, weight: .semibold, design: .rounded)).monospacedDigit()
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(size == .circle ? 30 : BoardMetrics.padding)
            case .big, .tall:
                VStack(alignment: .leading, spacing: 12) {
                    BoardFaceHeader(title: "World Clock", symbol: "globe")
                    ForEach(cities.prefix(6), id: \.identifier) { tz in
                        HStack(spacing: 12) {
                            BoardAnalogClock(date: shifted(now, tz), showsSeconds: false).frame(width: 40, height: 40)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(Self.city(tz)).font(.system(size: 16, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
                                Text(Self.offset(tz, at: now)).font(.system(size: 13)).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 4)
                            Text(time(now, tz)).font(.system(size: 22, weight: .semibold, design: .rounded)).monospacedDigit()
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(BoardMetrics.padding)
            }
        }
    }

    private func time(_ date: Date, _ tz: TimeZone) -> String {
        var style = Date.FormatStyle.dateTime.hour().minute()
        style.timeZone = tz
        return date.formatted(style)
    }

    /// The analog dial uses the device calendar, so shift the instant by the zone difference.
    private func shifted(_ date: Date, _ tz: TimeZone) -> Date {
        date.addingTimeInterval(TimeInterval(tz.secondsFromGMT(for: date) - TimeZone.current.secondsFromGMT(for: date)))
    }
}

// MARK: Activity / streak

struct BoardActivityFace: View {
    let size: BoardWidgetSize
    /// Minutes a day, chosen in the widget's settings. It used to be a
    /// hard-coded 30 nobody had agreed to.
    var goal = 30

    var body: some View {
        // Ticks with the clock: the old face read the store once and
        // then sat at whatever it first showed.
        TimelineView(.everyMinute) { context in content(now: context.date) }
    }

    private func content(now: Date) -> some View {
        let store = BoardStore.shared
        let goal = max(1, self.goal)
        let today = store.minutesToday(now: now)
        let week = (0..<7).reversed().map { store.minutes(daysAgo: $0, now: now) }
        let peak = max(goal, week.max() ?? 1)
        let progress = min(1, Double(today) / Double(goal))
        return Group {
            switch BoardFamily(size) {
            case .inline:
                HStack(spacing: 12) {
                    ring(progress, line: 7).frame(width: 40, height: 40)
                    Text("\(today)").font(.system(size: 28, weight: .bold, design: .rounded)).monospacedDigit()
                    Text("min today").font(.system(size: 15, weight: .medium)).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    bars(week, peak: peak, height: 30, width: 6)
                }
                .padding(.horizontal, 24)
            case .round:
                ZStack {
                    ring(progress, line: 12)
                    VStack(spacing: 0) {
                        Text("\(today)").font(.system(size: 40, weight: .bold, design: .rounded)).monospacedDigit()
                        Text("min").font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                    }
                }
                .padding(22)
            case .square:
                VStack(alignment: .leading, spacing: 6) {
                    BoardFaceHeader(title: "Time in modula", symbol: "chart.bar.fill")
                    Spacer(minLength: 0)
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text("\(today)").font(.system(size: 44, weight: .bold, design: .rounded)).monospacedDigit()
                        Text("min").font(.system(size: 15, weight: .semibold)).foregroundStyle(.secondary)
                    }
                    bars(week, peak: peak, height: 34, width: 10)
                }
                .padding(BoardMetrics.padding)
            case .wide, .big, .tall:
                VStack(alignment: .leading, spacing: 10) {
                    BoardFaceHeader(title: "Time in modula", symbol: "chart.bar.fill", trailing: "Goal \(goal) min")
                    HStack(alignment: .bottom, spacing: 16) {
                        VStack(alignment: .leading, spacing: 0) {
                            Text("\(today)").font(.system(size: 52, weight: .bold, design: .rounded)).monospacedDigit()
                            Text("minutes today").font(.system(size: 14, weight: .semibold)).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        ring(progress, line: 10).frame(width: 74, height: 74)
                    }
                    Spacer(minLength: 0)
                    bars(week, peak: peak, height: size == .medium ? 34 : 120, width: size == .tall ? 12 : 22, labelled: true)
                    if size == .large || size == .extraLarge || size == .tall {
                        HStack {
                            stat("Week", "\(week.reduce(0, +)) min")
                            Spacer()
                            stat("Average", "\(week.reduce(0, +) / 7) min")
                            Spacer()
                            stat("Streak", "\(store.streak) d")
                        }
                    }
                }
                .padding(BoardMetrics.padding)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Time in modula: \(today) minutes today")
    }

    private func ring(_ progress: Double, line: CGFloat) -> some View {
        ZStack {
            Circle().stroke(Color.primary.opacity(0.14), lineWidth: line)
            Circle().trim(from: 0, to: max(0.02, progress))
                .stroke(Color.green, style: StrokeStyle(lineWidth: line, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
    }

    private func bars(_ values: [Int], peak: Int, height: CGFloat, width: CGFloat, labelled: Bool = false) -> some View {
        let cal = Calendar.current
        return HStack(alignment: .bottom, spacing: 6) {
            ForEach(values.indices, id: \.self) { i in
                VStack(spacing: 3) {
                    Capsule()
                        .fill(i == values.count - 1 ? Color.green : Color.primary.opacity(0.35))
                        .frame(width: width, height: max(4, height * CGFloat(values[i]) / CGFloat(max(peak, 1))))
                        .frame(height: height, alignment: .bottom)
                    if labelled {
                        let day = cal.date(byAdding: .day, value: i - (values.count - 1), to: Date()) ?? Date()
                        Text(day, format: .dateTime.weekday(.narrow)).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: labelled ? .infinity : nil)
            }
        }
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 17, weight: .bold, design: .rounded)).monospacedDigit()
        }
    }
}

struct BoardStreakFace: View {
    let size: BoardWidgetSize
    /// Round 8: confetti the first time the streak reaches 3, 7, 14, 30… days.
    @State private var milestone = 0

    var body: some View {
        // This iPhone's recorded days only. The Moliboo's own streak is
        // a different run and lives on Moliboo Care; taking the larger
        // of the two claimed days neither had recorded.
        let streak = BoardStore.shared.streak
        content(streak)
            .modulaBurst(trigger: milestone, style: BoardFamily(size) == .round ? .stars : .confetti)
            .task(id: streak) {
                let key = "board.streak.celebrated"
                guard let hit = ModulaMilestones.newlyReached(streak, among: ModulaMilestones.streakDays,
                                                              celebrated: UserDefaults.standard.integer(forKey: key)) else { return }
                UserDefaults.standard.set(hit, forKey: key)
                try? await Task.sleep(for: .milliseconds(600))
                milestone = hit
            }
    }

    @ViewBuilder
    private func content(_ streak: Int) -> some View {
        switch BoardFamily(size) {
        case .wide, .big, .tall:
            VStack(alignment: .leading, spacing: 12) {
                BoardFaceHeader(title: "Streak", symbol: "flame.fill")
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("\(streak)").font(.system(size: 56, weight: .bold, design: .rounded)).monospacedDigit()
                    Text(streak == 1 ? "day" : "days").font(.system(size: 17, weight: .semibold)).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                // A weekday lights only when that day was recorded. The
                // old strip inferred the week from the total, so a count
                // of five always drew five flames ending today whether
                // or not those days ever happened. With no recorded days
                // yet there is no strip at all, only the count.
                let recorded = BoardStore.shared.recordedDays
                if recorded.isEmpty {
                    Text("Days you open modula will show here.")
                        .font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
                } else {
                    HStack(spacing: 8) {
                        ForEach(Array(BoardScreenTime.recordedWeek(days: recorded, today: Date()).enumerated()), id: \.offset) { _, day in
                            VStack(spacing: 4) {
                                Image(systemName: day.recorded ? "flame.fill" : "circle").font(.system(size: 16, weight: .semibold))
                                    .foregroundStyle(day.recorded ? Color.orange : Color.primary.opacity(0.25))
                                Text(day.date, format: .dateTime.weekday(.narrow)).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                }
            }
            .padding(BoardMetrics.padding)
        default:
            BoardMetricFace(size: size, value: "\(streak)", label: streak == 1 ? "day streak" : "day streak", symbol: "flame.fill", tint: .orange)
        }
    }
}

/// Find 447: Your Days. Opt-in from the gallery, private to this iPhone,
/// hideable from its own settings without removing it, and paused while
/// acting as another identity (the store behind it is the main account's
/// Board, not an acting-aware one). No streak, no goal, no comparison,
/// and no public surface anywhere: the profile posting grid is a
/// different, public thing and stays separate.
struct BoardDayHeatmapFace: View {
    let size: BoardWidgetSize
    var hidden = false

    /// Medium and large are the offered sizes; a Smart Stack can still
    /// show this face at another size, so every size gets a true grid or
    /// a true sentence, never a squeezed pretend one.
    private var weekCount: Int {
        switch size {
        case .small, .circle, .tall: 13
        case .medium, .large, .extraLarge, .pill: 26
        }
    }

    var body: some View {
        if hidden {
            BoardStatusFace(size: size, title: "Your Days", symbol: "eye.slash",
                            message: "Hidden. Tap to show your days again in its settings.")
        } else {
            TimelineView(.everyMinute) { context in content(now: context.date) }
        }
    }

    private func content(now: Date) -> some View {
        let weeks = BoardStore.shared.dayHeatmap(weeks: weekCount, now: now)
        let days = weeks.flatMap { $0 }
        let summary = BoardDayHeatmap.summary(days: days, weeks: weekCount)
        return Group {
            if size == .pill {
                HStack(spacing: 10) {
                    Image(systemName: "square.grid.3x3.fill")
                        .font(.system(size: 18, weight: .semibold)).foregroundStyle(.secondary)
                    Text(summary).font(.system(size: 14, weight: .medium))
                        .lineLimit(2).minimumScaleFactor(0.7)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 24)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    BoardFaceHeader(title: "Your Days", symbol: "square.grid.3x3.fill",
                                    trailing: "\(BoardDayHeatmap.activeDays(days)) days")
                    if BoardDayHeatmap.activeDays(days) == 0 {
                        Spacer(minLength: 0)
                        Text("Days you open modula will show here, on this iPhone only.")
                            .font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                    } else {
                        grid(weeks)
                        if size == .large || size == .extraLarge {
                            Text("Blank days are just blank. Private to this iPhone; tap for the months in words.")
                                .font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                                .lineLimit(2).minimumScaleFactor(0.8)
                        }
                    }
                }
                .padding(BoardMetrics.padding)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Your Days. \(summary) Tap for the months in words, or to hide this.")
        .accessibilityIdentifier("board.dayHeatmap")
    }

    private func grid(_ weeks: [[BoardDayHeatmap.Day]]) -> some View {
        GeometryReader { proxy in
            let gap: CGFloat = 3
            let columns = CGFloat(max(1, weeks.count))
            let side = max(3, min((proxy.size.width - gap * (columns - 1)) / columns,
                                  (proxy.size.height - gap * 6) / 7))
            HStack(alignment: .top, spacing: gap) {
                ForEach(Array(weeks.enumerated()), id: \.offset) { _, week in
                    VStack(spacing: gap) {
                        ForEach(Array(week.enumerated()), id: \.offset) { _, day in
                            RoundedRectangle(cornerRadius: min(3, side * 0.3), style: .continuous)
                                .fill(day.isFuture ? Color.clear : fill(day.level))
                                .frame(width: side, height: side)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityHidden(true)
    }

    /// One hue, four strengths, and a neutral blank. The summary and the
    /// months in words carry the same facts, so colour is never alone.
    private func fill(_ level: Int) -> Color {
        switch level {
        case 1: Color.green.opacity(0.28)
        case 2: Color.green.opacity(0.5)
        case 3: Color.green.opacity(0.75)
        case 4: Color.green
        default: Color.primary.opacity(0.08)
        }
    }
}

// MARK: Today

struct BoardTodayFace: View {
    let size: BoardWidgetSize

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { ctx in
            let now = ctx.date
            let cal = Calendar.current
            let progress = BoardWeekMath.dayProgress(now, calendar: cal)
            switch BoardFamily(size) {
            case .inline:
                HStack(spacing: 10) {
                    Text(now, format: .dateTime.weekday(.wide)).font(.system(size: 17, weight: .semibold)).foregroundStyle(.red)
                    Text(now, format: .dateTime.day().month(.wide)).font(.system(size: 17, weight: .semibold))
                    Spacer(minLength: 0)
                    Text("\(Int(progress * 100))%").font(.system(size: 15, weight: .semibold)).foregroundStyle(.secondary).monospacedDigit()
                }
                .padding(.horizontal, 24)
            case .round:
                VStack(spacing: 0) {
                    Text(now, format: .dateTime.weekday(.abbreviated)).font(.system(size: 15, weight: .bold)).foregroundStyle(.red).textCase(.uppercase)
                    Text(now, format: .dateTime.day()).font(.system(size: 64, weight: .light, design: .rounded))
                    Text("\(Int(progress * 100))% of today").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).monospacedDigit()
                }
            case .square:
                VStack(alignment: .leading, spacing: 0) {
                    Text(now, format: .dateTime.weekday(.wide)).font(.system(size: 13, weight: .bold)).foregroundStyle(.red).textCase(.uppercase)
                        .lineLimit(1).minimumScaleFactor(0.7)
                    Text(now, format: .dateTime.day()).font(.system(size: 56, weight: .light, design: .rounded))
                        .lineLimit(1).padding(.top, -2)
                    Text(now, format: .dateTime.month(.wide)).font(.system(size: 14, weight: .semibold)).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    ProgressView(value: progress).tint(.primary)
                    Text("\(Int(progress * 100))% of today · week \(cal.component(.weekOfYear, from: now))").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary).padding(.top, 4)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(BoardMetrics.padding)
            case .wide:
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(now, format: .dateTime.weekday(.wide)).font(.system(size: 13, weight: .bold)).foregroundStyle(.red).textCase(.uppercase)
                        Text(now, format: .dateTime.day()).font(.system(size: 56, weight: .light, design: .rounded))
                        Text(now, format: .dateTime.month(.wide)).font(.system(size: 14, weight: .semibold)).foregroundStyle(.secondary)
                    }
                    .frame(width: 110, alignment: .leading)
                    VStack(alignment: .leading, spacing: 10) {
                        weekStrip(now)
                        Spacer(minLength: 0)
                        ProgressView(value: progress).tint(.primary)
                        Text("\(Int(progress * 100))% of today · week \(cal.component(.weekOfYear, from: now))")
                            .font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                    }
                }
                .padding(BoardMetrics.padding)
            case .big, .tall:
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(now, format: .dateTime.month(.wide)).font(.system(size: 17, weight: .bold)).foregroundStyle(.red)
                        Spacer(minLength: 0)
                        Text(now, format: .dateTime.weekday(.wide).day()).font(.system(size: 15, weight: .semibold)).foregroundStyle(.secondary)
                    }
                    monthGrid(now, compact: size == .tall)
                    Spacer(minLength: 0)
                    ProgressView(value: progress).tint(.primary)
                    Text("\(Int(progress * 100))% of today").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                }
                .padding(BoardMetrics.padding)
            }
        }
    }

    private func weekStrip(_ now: Date) -> some View {
        let cal = Calendar.current
        let days = BoardWeekMath.week(containing: now, calendar: cal)
        return HStack(spacing: 2) {
            ForEach(days, id: \.self) { d in
                let isToday = cal.isDate(d, inSameDayAs: now)
                VStack(spacing: 3) {
                    Text(d, format: .dateTime.weekday(.narrow)).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                    Text(d, format: .dateTime.day()).font(.system(size: 14, weight: isToday ? .bold : .regular, design: .rounded))
                        .foregroundStyle(isToday ? Color.white : Color.primary)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(isToday ? Color.red : .clear))
                }
                .frame(maxWidth: .infinity)
            }
        }
    }


    private func monthGrid(_ now: Date, compact: Bool) -> some View {
        let cal = Calendar.current
        let start = cal.date(from: cal.dateComponents([.year, .month], from: now)) ?? now
        let days = cal.range(of: .day, in: .month, for: now)?.count ?? 30
        let lead = (cal.component(.weekday, from: start) - cal.firstWeekday + 7) % 7
        let today = cal.component(.day, from: now)
        let cells: [Int] = Array(repeating: 0, count: lead) + Array(1...days)
        let symbols = cal.veryShortStandaloneWeekdaySymbols
        let ordered = Array(symbols[(cal.firstWeekday - 1)...] + symbols[..<(cal.firstWeekday - 1)])
        return VStack(spacing: compact ? 4 : 6) {
            HStack(spacing: 0) {
                ForEach(Array(ordered.enumerated()), id: \.offset) { _, s in
                    Text(s).font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary).frame(maxWidth: .infinity)
                }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: compact ? 4 : 6) {
                ForEach(Array(cells.enumerated()), id: \.offset) { _, day in
                    Text(day == 0 ? "" : "\(day)")
                        .font(.system(size: compact ? 11 : 14, weight: day == today ? .bold : .regular, design: .rounded))
                        .foregroundStyle(day == today ? Color.white : Color.primary)
                        .frame(width: compact ? 20 : 30, height: compact ? 20 : 30)
                        .background(Circle().fill(day == today ? Color.red : .clear))
                }
            }
        }
    }
}

// MARK: Notes / Moliboo / Connect / gated

struct BoardNotesFace: View {
    let size: BoardWidgetSize
    let text: String

    var body: some View {
        let empty = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let shown = empty ? "Tap to write something." : text
        VStack(alignment: .leading, spacing: 8) {
            BoardFaceHeader(title: "Note", symbol: "note.text")
            Text(shown)
                .font(.system(size: size == .small ? 15 : 17, weight: empty ? .regular : .medium))
                .foregroundStyle(empty ? .secondary : .primary)
                .minimumScaleFactor(0.6)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(size == .circle ? 30 : BoardMetrics.padding)
        .background(alignment: .top) {
            LinearGradient(colors: [Color.yellow.opacity(0.22), .clear], startPoint: .top, endPoint: .center)
        }
    }
}

/// Your Moliboo — the Genesis resident, by name, from the same centre
/// Moliboo Care reads. This tile used to draw a generic empty-state
/// mascot and call it your companion; an unresolved resident now says
/// so honestly and shows no being at all.
struct BoardMolibooFace: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppEnvironment.self) private var app: AppEnvironment?
    let size: BoardWidgetSize
    @State private var pets = 0
    @State private var bounce = false
    @State private var reaction: String?
    private static let reactions = ["Hehe!", "More pats!", "♥", "Yay!", "That tickles!", "Best day!"]

    private var residentState: MolibooResidentState { MolibooResidentCenter.shared.state }

    var body: some View {
        Group {
            if let companion = residentState.companion {
                pettable(companion)
            } else {
                BoardStatusFace(size: size, title: "Moliboo", symbol: "pawprint.fill",
                                message: residentState.unresolvedTitle ?? "Your Moliboo",
                                isLoading: residentState == .loading)
            }
        }
        .task {
            guard let app else { return }
            await MolibooResidentCenter.shared.load(client: app.client, accountID: app.auth.account?.accountId)
        }
    }

    private func pettable(_ companion: MolibooGenesisCompanion) -> some View {
        face(companion)
            .scaleEffect(bounce ? 1.08 : 1, anchor: .bottom)
            .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.42), value: bounce)
            .overlay(alignment: .top) {
                if let reaction {
                    Text(reaction)
                        .font(.system(size: 14, weight: .bold, design: .rounded))
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Capsule().fill(Color.white))
                        .foregroundStyle(.black)
                        .padding(.top, 10)
                        .transition(.scale(scale: 0.5, anchor: .bottom).combined(with: .opacity))
                        .id(reaction + "\(pets)")
                }
            }
            .contentShape(Rectangle())
            // Pet your Moliboo: a bounce, a haptic and a little speech bubble.
            .onTapGesture {
                pets += 1
                bounce = true
                HapticEngine.shared.play(.lightImpact)
                let line = Self.reactions.randomElement() ?? "♥"
                withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.7)) { reaction = line }
                let count = pets
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(140))
                    bounce = false
                    try? await Task.sleep(for: .milliseconds(1000))
                    if pets == count { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { reaction = nil } }
                }
            }
            .accessibilityAction(named: "Pet \(companion.displayName)") { pets += 1; HapticEngine.shared.play(.lightImpact) }
            .modulaBurst(trigger: pets, style: .hearts, colors: ModulaBurstPalette.hearts, haptic: false)
    }

    @ViewBuilder
    private func face(_ companion: MolibooGenesisCompanion) -> some View {
        let hour = Calendar.current.component(.hour, from: Date())
        let line = HomeMolibooGreeting.mood(hour: hour, streak: MascotProgressStore.shared.streak)
        switch BoardFamily(size) {
        case .round:
            figure(companion, 124)
        case .inline:
            HStack(spacing: 12) {
                figure(companion, 58)
                Text(companion.displayName).font(.system(size: 17, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 22)
        case .square:
            VStack(spacing: 4) {
                figure(companion, 98)
                Text(companion.displayName).font(.system(size: 15, weight: .bold, design: .rounded))
                    .lineLimit(1).minimumScaleFactor(0.6)
                Text(line).font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).minimumScaleFactor(0.6)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
        case .wide:
            HStack(spacing: 14) {
                figure(companion, 132)
                VStack(alignment: .leading, spacing: 4) {
                    Text(companion.displayName).font(.system(size: 19, weight: .bold, design: .rounded))
                        .lineLimit(1).minimumScaleFactor(0.6)
                    Text(line).font(.system(size: 16, weight: .semibold)).foregroundStyle(.secondary)
                        .minimumScaleFactor(0.6).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(BoardMetrics.padding)
        case .big, .tall:
            VStack(spacing: 10) {
                Spacer(minLength: 0)
                figure(companion, size == .tall ? 140 : 210)
                Text(companion.displayName).font(.system(size: 22, weight: .bold, design: .rounded))
                    .lineLimit(1).minimumScaleFactor(0.6)
                Text(line).font(.system(size: 17, weight: .semibold)).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).minimumScaleFactor(0.6)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(BoardMetrics.padding)
        }
    }

    @ViewBuilder
    private func figure(_ companion: MolibooGenesisCompanion, _ height: CGFloat) -> some View {
        if let dna = companion.dna {
            MolibooGenesisDNAFigure(dna: dna, size: height)
        } else {
            Image(systemName: "pawprint.fill").font(.system(size: height * 0.4)).foregroundStyle(.secondary)
                .frame(height: height)
        }
    }
}

/// A tile somebody already has whose data source does not exist. Not
/// "coming soon" — nothing is promised — and never an invented forecast
/// or a locally made-up Modula Number. It says what is missing and how
/// to take it off the Board; tapping it opens its settings, where
/// Remove Widget is.
struct BoardGatedFace: View {
    let kind: BoardWidgetKind
    let size: BoardWidgetSize

    private var reason: String {
        switch kind {
        case .weather: "modula has no weather service, so there is no forecast to show."
        case .connectNumber: "No modula Number has been issued to you, so there is no number to show."
        default: "This widget has no data source."
        }
    }

    var body: some View {
        Group {
            if size == .pill {
                HStack(spacing: 10) {
                    Image(systemName: kind.symbol).font(.system(size: 20, weight: .semibold)).foregroundStyle(.secondary)
                    Text(kind.title).font(.system(size: 17, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
                    Spacer(minLength: 0)
                    Text("Not available").font(.system(size: 14, weight: .medium)).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 24)
            } else {
                VStack(spacing: 8) {
                    // Find 109: not an ongoing state, so nothing pulses.
                    Image(systemName: kind.symbol).font(.system(size: size == .small || size == .circle ? 28 : 40, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text(kind.title).font(.system(size: 16, weight: .semibold)).multilineTextAlignment(.center)
                    Text(reason).font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
                        .multilineTextAlignment(.center).minimumScaleFactor(0.7)
                    if size != .circle {
                        Text("Tap to remove it.").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                    }
                }
                .padding(size == .circle ? 30 : BoardMetrics.padding)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(kind.title), not available. \(reason) Tap to remove it.")
    }
}

// MARK: Battery

struct BoardBatteryFace: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let size: BoardWidgetSize
    @State private var level: Float = UIDevice.current.batteryLevel
    @State private var charging = UIDevice.current.batteryState == .charging || UIDevice.current.batteryState == .full

    var body: some View {
        let pct = level < 0 ? nil : Int(level * 100)
        let tint: Color = pct.map { $0 <= 20 } == true ? .red : .green
        Group {
            switch BoardFamily(size) {
            case .inline:
                HStack(spacing: 12) {
                    Image(systemName: charging ? "bolt.fill" : "iphone").font(.system(size: 18, weight: .semibold))
                    Capsule().fill(Color.primary.opacity(0.14)).frame(height: 12)
                        .overlay(alignment: .leading) {
                            GeometryReader { g in Capsule().fill(tint).frame(width: g.size.width * CGFloat(max(0.03, level))) }
                        }
                    Text(pct.map { "\($0)%" } ?? "—").font(.system(size: 20, weight: .bold, design: .rounded)).monospacedDigit()
                }
                .padding(.horizontal, 24)
            case .round, .square:
                ring(pct, tint: tint, line: 10, font: 26).padding(size == .circle ? 22 : 26)
            case .wide, .big, .tall:
                HStack(spacing: 20) {
                    ring(pct, tint: tint, line: 12, font: 30).frame(width: 130, height: 130)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("iPhone").font(.system(size: 17, weight: .semibold))
                        Text(charging ? "Charging" : (pct.map { $0 <= 20 } == true ? "Low battery" : "On battery"))
                            .font(.system(size: 15)).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(BoardMetrics.padding)
            }
        }
        .onAppear {
            UIDevice.current.isBatteryMonitoringEnabled = true
            level = UIDevice.current.batteryLevel
            charging = UIDevice.current.batteryState == .charging || UIDevice.current.batteryState == .full
        }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.batteryLevelDidChangeNotification)) { _ in level = UIDevice.current.batteryLevel }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.batteryStateDidChangeNotification)) { _ in
            charging = UIDevice.current.batteryState == .charging || UIDevice.current.batteryState == .full
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Battery \(pct.map { "\($0) percent" } ?? "unknown")\(charging ? ", charging" : "")")
    }

    private func ring(_ pct: Int?, tint: Color, line: CGFloat, font: CGFloat) -> some View {
        ZStack {
            Circle().stroke(Color.primary.opacity(0.14), lineWidth: line)
            Circle().trim(from: 0, to: CGFloat(max(0, level)))
                .stroke(tint, style: StrokeStyle(lineWidth: line, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(reduceMotion ? nil : .spring(response: 0.6, dampingFraction: 0.8), value: level)
            VStack(spacing: 2) {
                Image(systemName: charging ? "bolt.fill" : "iphone").font(.system(size: 16, weight: .bold))
                    .symbolEffect(.pulse, options: .repeating, isActive: ModulaMotionPolicy.current(systemReduceMotion: reduceMotion).isActive(charging))
                Text(pct.map { "\($0)%" } ?? "—").font(.system(size: font, weight: .bold, design: .rounded)).monospacedDigit()
                    .contentTransition(.numericText())
            }
        }
    }
}

// MARK: App-backed faces (AppEnvironment optional)

struct BoardMessagesFace: View {
    let size: BoardWidgetSize
    @Environment(AppEnvironment.self) private var app: AppEnvironment?

    var body: some View {
        Group { content }
            .task { await app?.messaging.loadInboxIfNeeded() }
    }

    @ViewBuilder
    private var content: some View {
        let store = app?.messaging
        let all = store?.boardConversations ?? []
        let state = store?.conversationState ?? .idle
        let presentation = BoardLoadPresentation.resolve(
            loaded: state == .loaded,
            failed: { if case .failed = state { return true }; return false }(),
            hasContent: !all.isEmpty)
        switch presentation {
        case .loading:
            BoardStatusFace(size: size, title: "Messages", symbol: "bubble.left.and.bubble.right.fill",
                            message: "Loading your chats…", isLoading: true)
        case .failed:
            BoardStatusFace(size: size, title: "Messages", symbol: "bubble.left.and.bubble.right.fill",
                            message: "Couldn't load your chats.")
        case .empty:
            BoardStatusFace(size: size, title: "Messages", symbol: "bubble.left.and.bubble.right.fill",
                            message: "No chats yet.")
        case .content:
            chats(all, unread: store?.accountUnreadCount)
        }
    }

    @ViewBuilder
    private func chats(_ all: [Conversation], unread: Int?) -> some View {
        switch BoardFamily(size) {
        case .inline, .round, .square:
            // The server's unread total, or a dash when it has not
            // answered — never a zero summed from the rows on screen.
            BoardMetricFace(size: size, value: unread.map { "\($0)" } ?? "—",
                            label: "unread",
                            symbol: "bubble.left.and.bubble.right.fill")
        case .wide, .big, .tall:
            let recent = Array(all.prefix(size == .medium ? 2 : size == .extraLarge ? 6 : 5))
            VStack(alignment: .leading, spacing: 8) {
                BoardFaceHeader(title: "Messages", symbol: "bubble.left.and.bubble.right.fill",
                                trailing: (unread ?? 0) > 0 ? "\(unread ?? 0) unread" : nil)
                // The shared chat row: snippet, time and unread count,
                // the way Home's Recent chats section reads.
                ForEach(recent) { c in
                    BoardChatRow(conversation: c, app: app)
                }
                Spacer(minLength: 0)
            }
            .padding(BoardMetrics.padding)
        }
    }
}

struct BoardModulesFace: View {
    let size: BoardWidgetSize
    @Environment(AppEnvironment.self) private var app: AppEnvironment?

    var body: some View {
        Group { content }
            .task {
                // `installationsLoaded` is the only thing that can back a
                // count; the catalogue alone landing cannot.
                guard let app, !app.catalogue.installationsLoaded else { return }
                await app.catalogue.load()
            }
    }

    @ViewBuilder
    private var content: some View {
        let catalogue = app?.catalogue
        let ids = catalogue?.installedIDs ?? []
        let installedProducts = (catalogue?.products ?? []).filter { ids.contains($0.moduleId) }
        // Home's modules section order — recently opened first, the
        // rest by name — so the widget and the section never disagree
        // about what "your modules" looks like.
        let recentIDs = ProductHubRecents.load()
        let recentSet = Set(recentIDs)
        let byID = Dictionary(installedProducts.map { ($0.moduleId, $0) }, uniquingKeysWith: { first, _ in first })
        let products = recentIDs.compactMap { byID[$0] }
            + installedProducts.filter { !recentSet.contains($0.moduleId) }.sorted { $0.name < $1.name }
        let presentation = BoardLoadPresentation.resolve(
            loaded: catalogue?.installationsLoaded == true,
            failed: catalogue?.error != nil && catalogue?.loading != true,
            hasContent: catalogue?.installationsLoaded == true && !ids.isEmpty)
        switch presentation {
        case .loading:
            BoardStatusFace(size: size, title: "Modules", symbol: "shippingbox.fill",
                            message: "Loading your modules…", isLoading: true)
        case .failed:
            BoardStatusFace(size: size, title: "Modules", symbol: "shippingbox.fill",
                            message: "Couldn't load your modules.")
        case .empty:
            BoardStatusFace(size: size, title: "Modules", symbol: "shippingbox.fill",
                            message: "Nothing installed yet. Tap to open Product Hub.")
        case .content:
            installed(ids: ids, products: products)
        }
    }

    @ViewBuilder
    private func installed(ids: Set<String>, products: [CatalogueProduct]) -> some View {
        switch BoardFamily(size) {
        case .inline, .round, .square:
            BoardMetricFace(size: size, value: "\(ids.count)", label: ids.count == 1 ? "module" : "modules", symbol: "shippingbox.fill")
        case .wide, .big, .tall:
            VStack(alignment: .leading, spacing: 12) {
                BoardFaceHeader(title: "Modules", symbol: "shippingbox.fill", trailing: "\(ids.count) installed")
                if products.isEmpty {
                    // Installed, but the catalogue did not describe them:
                    // say that, rather than "install modules".
                    Spacer(minLength: 0)
                    Text("Your installed modules couldn't be listed. Tap to open Product Hub.")
                        .font(.system(size: 15)).foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                } else {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 12) {
                        ForEach(products.prefix(size == .medium ? 3 : 11)) { product in
                            Button {
                                app?.navigation.open(.module(product.moduleId, localPath: nil))
                                HapticEngine.shared.play(.navigation)
                            } label: {
                                VStack(spacing: 4) {
                                    ProductArtwork(product: product, size: 52)
                                    Text(product.name).font(.system(size: 11, weight: .semibold)).lineLimit(2).minimumScaleFactor(0.7)
                                }
                            }
                            .buttonStyle(ModulaPressStyle(scale: 0.9, haptic: nil))
                        }
                        // The section's other half: a way in to add the
                        // next one, drawn as a dashed empty slot.
                        Button {
                            app?.navigation.open(.productHub(.featured))
                            HapticEngine.shared.play(.navigation)
                        } label: {
                            VStack(spacing: 4) {
                                Image(systemName: "plus")
                                    .font(.system(size: 20, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 52, height: 52)
                                    .background(Circle().strokeBorder(Color.primary.opacity(0.25), style: StrokeStyle(lineWidth: 1.2, dash: [4, 3])))
                                Text("Add").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                            }
                        }
                        .buttonStyle(ModulaPressStyle(scale: 0.9, haptic: nil))
                        .accessibilityLabel("Add a module")
                    }
                    Spacer(minLength: 0)
                }
            }
            .padding(BoardMetrics.padding)
        }
    }
}

struct BoardQuickActions: View {
    let size: BoardWidgetSize
    @Environment(AppEnvironment.self) private var app: AppEnvironment?
    /// The same actions Home's quick-actions row shows, in the same
    /// order, from the same stored set: one customisable list for both
    /// surfaces (long-press the Home row to change it). The widget used
    /// to keep a second fixed list — Write, Search, Chats, Calls… —
    /// that drifted from the section it mirrors.
    @AppStorage(HomeQuickAction.storageKey) private var quickActionsRaw = HomeQuickAction.defaultRaw

    private var items: [HomeQuickAction] { HomeQuickAction.decode(quickActionsRaw) }

    var body: some View {
        switch BoardFamily(size) {
        case .inline:
            HStack(spacing: 0) {
                ForEach(items.prefix(4)) { item in button(item, diameter: 50).frame(maxWidth: .infinity) }
            }
            .padding(.horizontal, 14)
        case .round, .square:
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 14) {
                ForEach(items.prefix(4)) { item in button(item, diameter: 60) }
            }
            .padding(size == .circle ? 26 : BoardMetrics.padding)
        case .wide:
            HStack(spacing: 10) {
                ForEach(items) { item in tile(item) }
            }
            .padding(12)
        case .big, .tall:
            LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: size == .tall ? 2 : 3), spacing: 10) {
                ForEach(items) { item in tile(item) }
            }
            .padding(12)
        }
    }

    /// Where each action goes — the same destinations as the Home row's
    /// own run(), including Vault's catalogue lookup.
    private func run(_ item: HomeQuickAction) {
        guard let app else { return }
        switch item {
        case .write: app.navigation.open(.compose(.post))
        case .create:
            if app.stories.capabilities.create { app.navigation.push(.stories(.create)) } else { app.navigation.open(.compose(.post)) }
        case .vault:
            if let product = app.catalogue.product("digital.modula.vault-notes") {
                app.navigation.open(.productHub(.module(product.id, .overview)))
            } else {
                app.navigation.open(.productHub(.featured))
            }
        case .moliboos: app.navigation.open(.settings(.moliboo))
        case .browse: app.navigation.open(.discover(.trending))
        case .reels: app.navigation.push(.reels(.feed))
        case .messages: app.navigation.push(.messages(.inbox))
        case .modules: app.navigation.open(.productHub(.featured))
        case .saved: app.navigation.open(.saved(.root))
        }
        HapticEngine.shared.play(.navigation)
    }

    /// A glass tile with the action's disc and its name; fills its share of the face.
    private func tile(_ item: HomeQuickAction) -> some View {
        Button {
            run(item)
        } label: {
            VStack(spacing: 6) {
                Spacer(minLength: 0)
                Image(systemName: item.symbol).font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Color.modulaOnPrimary)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(Color.modulaPrimaryFill))
                Text(item.title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.primary)
                    .lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.primary.opacity(0.07)))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.6))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(ModulaPressStyle(scale: 0.94, haptic: nil))
        .accessibilityLabel(item.title)
    }

    private func button(_ item: HomeQuickAction, diameter: CGFloat) -> some View {
        Button {
            run(item)
        } label: {
            Image(systemName: item.symbol).font(.system(size: diameter * 0.36, weight: .semibold))
                .foregroundStyle(Color.modulaOnPrimary)
                .frame(width: diameter, height: diameter)
                .background(Circle().fill(Color.modulaPrimaryFill))
        }
        .buttonStyle(ModulaPressStyle(scale: 0.9, haptic: nil))
        .accessibilityLabel(item.title)
    }
}


struct BoardFavouritesFace: View {
    let size: BoardWidgetSize
    @Environment(AppEnvironment.self) private var app: AppEnvironment?

    var body: some View {
        let favs: [CallsContact] = app.map { app in app.calls.favourites.compactMap { CallsDirectory.contact(forConversation: $0, app: app) } } ?? []
        let family = BoardFamily(size)
        let limit = family == .inline ? 4 : (family == .square || family == .round ? 4 : (family == .wide ? 4 : 8))
        let shown = Array(favs.prefix(limit))
        Group {
            if shown.isEmpty {
                // Compact at every size, in the Home section's own
                // words: one short line, not a centred billboard for
                // an empty list.
                Group {
                    if family == .inline {
                        HStack(spacing: 8) {
                            Image(systemName: "star.circle.fill").font(.system(size: 20, weight: .semibold)).foregroundStyle(.yellow)
                            Text("Star people in Calls to call them from Home.")
                                .font(.system(size: 14, weight: .medium)).foregroundStyle(.secondary)
                                .lineLimit(1).minimumScaleFactor(0.8)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 24)
                    } else {
                        VStack(alignment: .leading, spacing: 8) {
                            BoardFaceHeader(title: "Favourites", symbol: "star.fill")
                            Text("Star people in Calls to call them from Home.")
                                .font(.system(size: 15, weight: .medium)).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                        .padding(size == .circle ? 28 : BoardMetrics.padding)
                    }
                }
            } else {
                switch family {
                case .inline:
                    HStack(spacing: 0) { ForEach(shown) { c in avatar(c, 50, labelled: false).frame(maxWidth: .infinity) } }
                        .padding(.horizontal, 14)
                case .round, .square:
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                        ForEach(shown) { c in avatar(c, 60, labelled: false) }
                    }
                    .padding(size == .circle ? 26 : BoardMetrics.padding)
                case .wide, .big, .tall:
                    VStack(alignment: .leading, spacing: 14) {
                        BoardFaceHeader(title: "Favourites", symbol: "star.fill")
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: size == .tall ? 2 : 4), spacing: 16) {
                            ForEach(shown) { c in avatar(c, 56, labelled: true) }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(BoardMetrics.padding)
                }
            }
        }
        // Favourites are conversation ids; without the inbox loaded they
        // resolve to nobody and the tile claimed there were none.
        .task { await app?.messaging.loadInboxIfNeeded() }
    }

    private func avatar(_ c: CallsContact, _ d: CGFloat, labelled: Bool) -> some View {
        Button {
            if let app, let id = c.conversationID { CallsActions.call(id, kind: .audio, app: app) }
        } label: {
            VStack(spacing: 5) {
                ModulaAvatar(initials: c.initials, url: c.avatarURL, size: d, name: c.name)
                if labelled { Text(c.name).font(.system(size: 12, weight: .semibold)).foregroundStyle(.primary).lineLimit(2).minimumScaleFactor(0.7) }
            }
        }
        .buttonStyle(ModulaPressStyle(scale: 0.92, haptic: .selection))
        .accessibilityLabel("Call \(c.name)")
    }
}

// MARK: Countdown / stopwatch

struct BoardCountdownFace: View {
    let size: BoardWidgetSize
    let title: String
    let target: String

    /// Nil until a date is chosen. The old face quietly counted down to
    /// Saturday and called it "Weekend", which is a different widget.
    private var targetDate: Date? { BoardISO.date(target) }

    private var shownTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Countdown" : trimmed
    }

    var body: some View {
        Group {
            if let targetDate {
                counting(to: targetDate)
            } else {
                BoardStatusFace(size: size, title: "Countdown", symbol: "hourglass",
                                message: "Tap to choose a date.")
            }
        }
    }

    private func counting(to targetDate: Date) -> some View {
        TimelineView(.periodic(from: .now, by: 60)) { ctx in
            let cal = Calendar.current
            let days = max(0, cal.dateComponents([.day], from: cal.startOfDay(for: ctx.date), to: cal.startOfDay(for: targetDate)).day ?? 0)
            let unit = days == 1 ? "day" : "days"
            switch BoardFamily(size) {
            case .inline:
                HStack(spacing: 10) {
                    Image(systemName: "hourglass").font(.system(size: 18, weight: .semibold))
                    Text(shownTitle).font(.system(size: 17, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
                    Spacer(minLength: 4)
                    Text("\(days)").font(.system(size: 26, weight: .bold, design: .rounded)).monospacedDigit()
                    Text(unit).font(.system(size: 15, weight: .medium)).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 24)
            case .round:
                VStack(spacing: 0) {
                    Text("\(days)").font(.system(size: 54, weight: .bold, design: .rounded)).monospacedDigit()
                    Text(unit).font(.system(size: 14, weight: .semibold)).foregroundStyle(.secondary)
                    Text(shownTitle).font(.system(size: 13, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.6).padding(.horizontal, 30)
                }
            default:
                VStack(alignment: .leading, spacing: 2) {
                    BoardFaceHeader(title: shownTitle, symbol: "hourglass")
                    Spacer(minLength: 0)
                    Text("\(days)").font(.system(size: size == .small ? 56 : 72, weight: .bold, design: .rounded)).monospacedDigit()
                        .contentTransition(.numericText())
                    Text("\(unit) to go").font(.system(size: 15, weight: .semibold)).foregroundStyle(.secondary)
                    Text(targetDate, format: .dateTime.weekday(.wide).day().month(.wide)).font(.system(size: 13)).foregroundStyle(.secondary)
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .padding(BoardMetrics.padding)
            }
        }
    }
}

struct BoardStopwatchFace: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Round 29 speed: the 10 Hz readout drops to 1 Hz while the app isn't active.
    @Environment(\.scenePhase) private var scenePhase
    let size: BoardWidgetSize
    var widgetID: String = ""
    private var state: BoardStopwatchState { BoardStore.shared.stopwatch(widgetID) }
    private var started: Date? { state.started }
    private var laps: [TimeInterval] { state.laps }

    private func update(_ change: (inout BoardStopwatchState) -> Void) {
        var next = state
        change(&next)
        withAnimation(reduceMotion ? nil : .snappy) { BoardStore.shared.setStopwatch(widgetID, next) }
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: started == nil ? 60 : (scenePhase == .active ? 0.1 : 1))) { ctx in
            let total = state.total(at: ctx.date)
            let family = BoardFamily(size)
            Group {
                switch family {
                case .inline:
                    HStack(spacing: 10) {
                        time(total, 30)
                        Spacer(minLength: 0)
                        controls(total, 44)
                    }
                    .padding(.leading, 26).padding(.trailing, 18)
                case .round, .square:
                    VStack(spacing: 12) {
                        time(total, 34)
                        HStack(spacing: 12) { controls(total, 48) }
                    }
                    .padding(BoardMetrics.padding)
                default:
                    VStack(alignment: .leading, spacing: 10) {
                        BoardFaceHeader(title: "Stopwatch", symbol: "stopwatch")
                        HStack {
                            time(total, 46)
                            Spacer(minLength: 0)
                            controls(total, 50)
                        }
                        ForEach(Array(laps.prefix(family == .wide ? 1 : 6).enumerated()), id: \.offset) { i, lap in
                            HStack {
                                Text("Lap \(laps.count - i)").foregroundStyle(.secondary)
                                Spacer()
                                Text(Self.format(lap)).monospacedDigit()
                            }
                            .font(.system(size: 15))
                            .transition(.move(edge: .top).combined(with: .opacity))
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(BoardMetrics.padding)
                }
            }
            .animation(reduceMotion ? nil : .snappy, value: laps)
        }
    }

    private func time(_ total: TimeInterval, _ font: CGFloat) -> some View {
        Text(Self.format(total)).font(.system(size: font, weight: .semibold, design: .rounded)).monospacedDigit()
            .lineLimit(1).minimumScaleFactor(0.5)
    }

    @ViewBuilder
    private func controls(_ total: TimeInterval, _ d: CGFloat) -> some View {
        Button {
            if started != nil { update { $0.laps.insert(total, at: 0) } } else { update { $0.elapsed = 0; $0.laps = [] } }
            HapticEngine.shared.play(.selection)
        } label: {
            Image(systemName: started != nil ? "flag.fill" : "arrow.counterclockwise").font(.system(size: d * 0.36, weight: .semibold))
                .frame(width: d, height: d).background(Circle().fill(Color.primary.opacity(0.14)))
        }
        .buttonStyle(ModulaPressStyle(scale: 0.9, haptic: nil))
        .accessibilityLabel(started != nil ? "Lap" : "Reset")
        Button { toggle() } label: {
            Image(systemName: started == nil ? "play.fill" : "pause.fill").font(.system(size: d * 0.38, weight: .bold))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: d, height: d)
                .background(Circle().fill(Color.modulaPrimaryFill)).foregroundStyle(Color.modulaOnPrimary)
        }
        .buttonStyle(ModulaPressStyle(scale: 0.9, haptic: .selection))
        .accessibilityLabel(started == nil ? "Start" : "Pause")
    }

    private func toggle() {
        update { st in
            if let s = st.started { st.elapsed += Date().timeIntervalSince(s); st.started = nil } else { st.started = Date() }
        }
    }

    static func format(_ t: TimeInterval) -> String {
        let cs = Int(t * 10) % 10, s = Int(t) % 60, m = Int(t) / 60
        return String(format: "%02d:%02d.%d", m, s, cs)
    }
}

// MARK: Board screen

/// The Board top blur's scroll policy (2026-12-16 freeze). The blur
/// saturates at 24 pt, but the raw offset was published unquantised
/// up to 130 pt on every scroll frame, and the state lives on
/// BoardView — so scrolling invalidated the whole non-lazy widget
/// page per frame long after the blur stopped changing. The geometry
/// change now reports only quantised steps inside the visual range:
/// at most seven values, none of them past saturation, and the
/// existing 0.2 s animation smooths the steps.
enum BoardTopBlurPolicy {
    static let saturation: CGFloat = 24
    static let step: CGFloat = 4

    static func quantisedOffset(_ offset: CGFloat) -> CGFloat {
        let clamped = min(max(offset, 0), saturation)
        return (clamped / step).rounded() * step
    }

    static func opacity(forQuantisedOffset offset: CGFloat) -> CGFloat {
        min(1, max(0, offset / saturation))
    }
}

/// The feed's bottom clearance, for a Board page scroll view
/// embedded in Home's Board tab: the feed reserves the floating
/// chrome's height as a scroll CONTENT MARGIN on its own scroll
/// view (`HomeVideoLayout.bottomScrollMargin`), so its last post
/// can always rest whole above the tab capsule. The Board's page
/// scroll views carried no margin of their own -- the shell's
/// stack-level margin lands on the Board's horizontal pager, not
/// on the vertical page scroll views inside it, and the trailing
/// spacer's allowance is measured from the embedded frame, whose
/// bottom safe-area inset is 0 under the tab row. The last widget
/// was left resting under the floating chrome (Andrei,
/// 2026-12-18 recording: the Messages card cut under the tab
/// bar). Same margin, same formula, on the scroll view itself.
/// Not embedded, nothing is applied: the pushed Board keeps the
/// clearance it already had, never an explicit zero over it.
private struct BoardEmbeddedBottomMargin: ViewModifier {
    let isEmbedded: Bool
    let metrics: ShellChromeMetrics

    func body(content: Content) -> some View {
        if isEmbedded {
            content.contentMargins(.bottom, HomeVideoLayout.bottomScrollMargin(metrics), for: .scrollContent)
        } else {
            content
        }
    }
}

struct BoardView: View {
    /// Inside Home's Board tab, under the text tabs: the Board keeps
    /// its pages, gallery, edit mode and toolbar, but stays in the
    /// frame it was given -- no claiming the safe areas, and no top
    /// edge blur under a row of plain text tabs.
    var isEmbedded = false
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.shellChromeMetrics) private var shellChromeMetrics
    @Environment(\.colorScheme) private var systemScheme
    private var store: BoardStore { BoardStore.shared }
    @State private var editing = false
    // Quantised scroll offset of the visible page (BoardTopBlurPolicy) — drives the top blur.
    @State private var topScroll: CGFloat = 0
    // Reopens on the page you last looked at.
    @AppStorage("board.lastPage") private var page = 0
    @State private var showsGallery = false
    @State private var configuringID: BoardConfigTarget?
    @State private var renaming = false
    @State private var pageName = ""
    // Custom reorder (no system drag preview: it renders outside the app environment).
    @State private var dragID: String?
    @State private var dragOrigin: CGPoint = .zero
    @State private var dragTranslation: CGSize = .zero
    @State private var lastSwap = Date.distantPast
    /// Find 479: guides for the drag in flight, empty at rest.
    @State private var snapGuides: [ModulaAlignment] = []

    /// How far a label chip hangs below its tile, so the last row keeps
    /// room for it. Labels take no grid room of their own.
    static let labelOverhang: CGFloat = 10

    /// 0 at rest, 1 once the visible page has scrolled ~24pt.
    private var topBlurOpacity: CGFloat { BoardTopBlurPolicy.opacity(forQuantisedOffset: topScroll) }

    var body: some View {
        let layout = store.layout
        GeometryReader { outer in
            let topClearance: CGFloat = isEmbedded ? 0 : outer.safeAreaInsets.top
            // The shell floats its accessory strip and tab capsule
            // over the Board in both of its homes — embedded in Home's
            // Board tab and pushed as its own page — so the last
            // widget must be able to rest clear of the chrome either
            // way. The standalone allowance (safe bottom + dots room)
            // never included the capsule, and the last tile sat half
            // under it (2026-12-15 QA for embedded; audit B11 for the
            // pushed page). Where no shell provides metrics the
            // environment default reserves nothing, so a shell-less
            // Board keeps the old allowance.
            let bottomClearance = BoardEdges.bottomClearance(safeBottom: outer.safeAreaInsets.bottom, pages: layout.pages.count)
                + shellChromeMetrics.reservedBottomHeight
            ZStack {
                // No wallpaper (deleted 2026-12-17): the canvas, and
                // the ambience lives inside the tiles themselves.
                ModulaPalette.resolve(app.appearance, scheme: systemScheme).canvas
                    .ignoresSafeArea(.all, edges: isEmbedded ? [] : .all)
                TabView(selection: $page) {
                    ForEach(Array(layout.pages.enumerated()), id: \.element.id) { index, boardPage in
                        pageView(boardPage, at: index, topClearance: topClearance, bottomClearance: bottomClearance).tag(index)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                // Round 19: widgets scroll under the glass navigation bar and the floating tab bar, and the
                // shared progressive blur (ModulaEdgeBlur) takes them out gradually at both edges instead of a hard cut.
                .ignoresSafeArea(.container, edges: isEmbedded ? [] : [.top, .bottom])
            }
            .overlay(alignment: .top) {
              if !isEmbedded {
                // Progressive blur under the inline nav bar (same component as
                // Discover/Profile): fades in as the page scrolls, so content
                // never collides with the bar. At rest nothing sits behind it.
                // One top blur, not two: an always-on wallpaper strip used to
                // sit under this one, so the Board's top edge was blurred
                // twice and settled into neither colour. The base is the
                // wallpaper's own tone, or the canvas when there is none.
                ModulaEdgeBlur(
                    edge: .top,
                    base: .canvas,
                    chrome: outer.safeAreaInsets.top + 44,
                    reduceTransparency: reduceTransparency || app.appearance.contrastTransparency == .reduceTransparency
                )
                .frame(height: outer.safeAreaInsets.top + 44 + ModulaEdgeBlur.restingFade)
                .opacity(topBlurOpacity)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: topBlurOpacity)
                .allowsHitTesting(false)
              } else {
                // Embedded under the fixed glass tabs: a short edge
                // fade once scrolled, so widgets no longer hard-clip
                // at the seam under the tabs (2026-12-15 QA).
                ModulaEdgeBlur(
                    edge: .top,
                    base: .canvas,
                    extendsIntoSafeArea: false,
                    reduceTransparency: reduceTransparency || app.appearance.contrastTransparency == .reduceTransparency
                )
                .frame(height: ModulaEdgeBlur.restingFade)
                .opacity(topBlurOpacity)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: topBlurOpacity)
                .allowsHitTesting(false)
              }
            }
            .overlay(alignment: .bottom) {
                ZStack(alignment: .bottom) {
                    // Embedded, no Board bottom blur: the shell chrome
                    // already floats there, and a blur under its glass
                    // was bars piling on bars. Dots sit above the chrome.
                    if !isEmbedded {
                        // Same contract as the top edge: held solid behind the
                        // floating tab bar and home indicator, then the one
                        // canonical fade above them.
                        ModulaEdgeBlur(edge: .bottom, base: .canvas,
                                       chrome: max(outer.safeAreaInsets.bottom, shellChromeMetrics.reservedBottomHeight))
                            .frame(height: max(outer.safeAreaInsets.bottom, shellChromeMetrics.reservedBottomHeight)
                                   + ModulaEdgeBlur.restingFade)
                    }
                    if layout.pages.count > 1 {
                        BoardPageDots(count: layout.pages.count, page: $page)
                            .padding(.bottom, shellChromeMetrics.reservedBottomHeight + 8)
                    }
                }
            }
        }
        .toolbarBackground(isEmbedded ? .automatic : .hidden, for: .navigationBar)
        // No forced scheme: wallpapers resolve luminous colours for the
        // scheme and canvas actually chosen (BoardWallpaperPaletteResolver).
        .navigationTitle(layout.pages.indices.contains(page) ? layout.pages[page].name : "Board")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbar }
        .sheet(isPresented: $showsGallery) {
            Group {
                // Shared-sheet step 4c: a searchable gallery, so .full.
                ModulaSheet(sizing: .full, contentScrolls: true) {
                    BoardWidgetGallery(page: min(page, max(0, store.layout.pages.count - 1)))
                }
            }
            .modulaSheetStyle()
        }
        .sheet(item: $configuringID) { target in
            Group {
                // Shared-sheet step 4c: settings length varies by widget,
                // so .form (half at rest, pull to full).
                ModulaSheet(sizing: .form, contentScrolls: true) {
                    BoardWidgetSettingsSheet(widgetID: target.id)
                }
            }
            .modulaSheetStyle()
        }
        .alert("Rename Page", isPresented: $renaming) {
            TextField("Name", text: $pageName)
            Button("Save") {
                let name = pageName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !name.isEmpty else { return }
                let index = page
                store.mutate { layout in
                    guard layout.pages.indices.contains(index) else { return }
                    layout.pages[index].name = String(name.prefix(24))
                }
            }
            Button("Cancel", role: .cancel) {}
        }
        .onChange(of: page) { _, _ in HapticEngine.shared.play(.selection) }
        .onChange(of: store.layout.pages.count) { _, count in
            if page >= count { page = max(0, count - 1) }
        }
        .onAppear {
            if page >= store.layout.pages.count { page = 0 }
            // Time in Modula is tracked by the app's scene phase, not by
            // this view appearing: entering the Board used to restart
            // the open interval and lose the day.
        }
        .overlay(alignment: .bottom) { undoPill }
        .task(id: store.lastRemoved?.widget.id) {
            // The Undo pill stays for 5 s after a removal.
            guard let shown = store.lastRemoved?.widget.id else { return }
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, store.lastRemoved?.widget.id == shown else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { store.clearUndo() }
        }
        .onDisappear { store.flush(); store.clearUndo(); app.boardEdit.isEditing = false }
        .onChange(of: editing) { _, isEditing in app.boardEdit.isEditing = isEditing }
        .accessibilityIdentifier("board.root")
    }

    /// "Widget removed · Undo": glass pill above the page dots; Undo puts it back in its old slot.
    @ViewBuilder
    private var undoPill: some View {
        if let removed = store.lastRemoved {
            HStack(spacing: 12) {
                Image(systemName: removed.widget.kind.symbol).font(.subheadline.weight(.semibold))
                Text("\(removed.widget.kind.title) removed")
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Button {
                    HapticEngine.shared.play(.success)
                    withAnimation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.78)) { _ = store.undoRemove() }
                } label: {
                    Text("Undo").font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.modulaPrimary)
                .accessibilityIdentifier("board.undoRemove")
            }
            .padding(.leading, 16).padding(.trailing, 6).padding(.vertical, 6)
            .modulaGlass(in: Capsule(), interactive: false)
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.bottom, store.layout.pages.count > 1 ? 64 : 28)
            .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
            .accessibilityElement(children: .contain)
        }
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarTrailing) {
            if editing {
                Button { stopEditing() } label: {
                    Text("Done").font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.modulaPrimary)
                .accessibilityIdentifier("board.done")
            } else {
                ModulaHeaderActionGroup {
                    addWidgetButton
                    // Edit gets its own visible control in the Board's
                    // chrome: it used to live only inside the overflow
                    // menu and behind a long press, so the Board read
                    // as fixed when it is anything but (audit B11
                    // follow-on). The menu keeps its own Edit Board
                    // item for anyone already looking there.
                    Button { startEditing() } label: {
                        Image(systemName: "square.and.pencil")
                    }
                    .accessibilityLabel("Edit Board")
                    .accessibilityIdentifier("board.edit")
                    Menu {
                        Button("Add Widget", systemImage: "plus.square.on.square") { showsGallery = true }
                        Button("Edit Board", systemImage: "square.and.pencil") { startEditing() }
                        Divider()
                        Button("New Page", systemImage: "plus.rectangle.on.rectangle") {
                            store.mutate { $0.pages.append(BoardPage(name: "Page \($0.pages.count + 1)", widgets: [])) }
                            withAnimation(reduceMotion ? nil : .snappy) { page = store.layout.pages.count - 1 }
                        }
                        Button("Rename Page", systemImage: "character.cursor.ibeam") {
                            pageName = store.layout.pages.indices.contains(page) ? store.layout.pages[page].name : ""
                            renaming = true
                        }
                        if store.layout.pages.count > 1 {
                            Button("Delete Page", systemImage: "trash", role: .destructive) {
                                let index = page
                                let before = store.layout
                                let name = before.pages.indices.contains(index) ? before.pages[index].name : "Page"
                                withAnimation(reduceMotion ? nil : .snappy) { page = max(0, index - 1) }
                                store.mutate { if $0.pages.indices.contains(index) { $0.pages.remove(at: index) } }
                                // New: a deleted page (and every widget on it) can be brought back.
                                offerLayoutUndo("“\(name)” deleted", symbol: "trash", snapshot: before, page: index)
                            }
                        }
                        Divider()
                        // Wallpapers are gone; the ambience is the
                        // tiles' own, from this one global theme set --
                        // the same treatment Home's tiles wear.
                        Menu("Tile Theme", systemImage: "square.grid.2x2") {
                            ForEach(BoardTileTheme.allCases) { theme in
                                Button {
                                    store.setTileTheme(theme)
                                } label: {
                                    if theme == store.tileTheme {
                                        Label(theme.title, systemImage: "checkmark")
                                    } else {
                                        Text(theme.title)
                                    }
                                }
                                .accessibilityIdentifier("board.tileTheme.\(theme.rawValue)")
                            }
                        }
                        .accessibilityIdentifier("board.tileTheme")
                        Toggle("Widget Labels", isOn: Binding(get: { store.layout.showsLabels }, set: { v in store.mutate { $0.showsLabels = v } }))
                        Button("Reset Board", systemImage: "arrow.counterclockwise", role: .destructive) {
                            let before = store.layout
                            let previousPage = page
                            dragID = nil
                            page = 0
                            withAnimation(reduceMotion ? nil : .spring) { store.reset() }
                            // Reset drops the open interval; the app is in
                            // front of the person, so a fresh one starts.
                            store.appBecameActive()
                            offerLayoutUndo("Board reset", symbol: "arrow.counterclockwise", snapshot: before, page: previousPage)
                        }
                    } label: {
                        Image(systemName: "ellipsis")
                    }
                    .accessibilityLabel("Board options")
                    .accessibilityIdentifier("board.menu")
                }
            }
        }
        if editing {
            ToolbarItem(placement: .topBarTrailing) { addWidgetButton }
        }
    }

    /// The "+" action, shared between the action group (at rest) and its own
    /// trailing item while editing (when Done takes the group's place).
    private var addWidgetButton: some View {
        Button { showsGallery = true } label: { Image(systemName: "plus") }
            .accessibilityLabel("Add widget")
            .accessibilityIdentifier("board.add")
    }

    /// Toast with Undo that restores `snapshot` and returns to `page`.
    private func offerLayoutUndo(_ message: String, symbol: String, snapshot: BoardLayout, page target: Int) {
        ModulaToastCenter.shared.show(message, symbol: symbol, actionTitle: "Undo") {
            HapticEngine.shared.play(.success)
            withAnimation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.8)) {
                store.restore(snapshot)
                page = min(max(0, target), max(0, snapshot.pages.count - 1))
            }
        }
    }

    private func moveToPage(_ widget: BoardWidget, pageID: String) {
        guard let target = store.layout.pages.firstIndex(where: { $0.id == pageID }) else { return }
        HapticEngine.shared.play(.success)
        withAnimation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.8)) {
            store.mutate { _ = $0.moveWidget(widget.id, toPage: pageID) }
            page = target
        }
    }

    private func startEditing() {
        guard !editing else { return }
        HapticEngine.shared.play(.success)
        withAnimation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.72)) { editing = true }
    }

    private func stopEditing() {
        dragID = nil
        withAnimation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.82)) { editing = false }
    }

    private func pageView(_ boardPage: BoardPage, at index: Int, topClearance: CGFloat, bottomClearance: CGFloat) -> some View {
        GeometryReader { geo in
            let inset = ModulaLayout.contentInset
            let grid = BoardGridGeometry(containerWidth: geo.size.width, inset: inset)
            let widgets = boardPage.widgets
            let packed = BoardGridPacker.packCached(widgets)
            let frames = grid.frames(packed.slots)
            // A sparse page in edit mode offers the next slot, dashed.
            // It is not a widget and is never stored.
            let addSlot = editing && !widgets.isEmpty && dragID == nil ? grid.nextSlot(after: widgets) : nil
            let shownRows = max(packed.rows, addSlot?.rows ?? 0)
            ScrollView {
                ZStack(alignment: .topLeading) {
                    Color.clear.frame(height: grid.contentHeight(rows: shownRows)
                                      + (store.layout.showsLabels && editing && !widgets.isEmpty ? Self.labelOverhang : 0))
                    if let addSlot {
                        addSlotButton
                            .frame(width: addSlot.frame.width, height: addSlot.frame.height)
                            .offset(x: addSlot.frame.minX, y: addSlot.frame.minY)
                            .transition(.opacity)
                    }
                    ForEach(widgets) { widget in
                        if let frame = frames[widget.id] {
                            let isDragged = dragID == widget.id
                            let origin = isDragged
                                ? CGPoint(x: dragOrigin.x + dragTranslation.width, y: dragOrigin.y + dragTranslation.height)
                                : frame.origin
                            BoardWidgetTile(widget: widget, editing: editing, lifted: isDragged, showsLabel: store.layout.showsLabels && editing,
                                            onTap: { tapped(widget) },
                                            onEdit: { configuringID = BoardConfigTarget(id: widget.id) },
                                            onRemove: { remove(widget.id) },
                                            onLongPress: { startEditing() },
                                            onDuplicate: { duplicate(widget, page: boardPage.id) },
                                            onEditBoard: { startEditing() },
                                            moveTargets: store.layout.pages.filter { $0.id != boardPage.id }.map { BoardPageTarget(id: $0.id, name: $0.name) },
                                            onMoveToPage: { moveToPage(widget, pageID: $0) })
                                .frame(width: frame.width, height: frame.height)
                                .offset(x: origin.x, y: origin.y)
                                .zIndex(isDragged ? 10 : 0)
                                .highPriorityGesture(reorderGesture(widget.id, frame: frame, frames: frames, pageID: boardPage.id),
                                                     including: editing ? .all : .subviews)
                                .transition(.scale(scale: 0.5).combined(with: .opacity))
                        }
                    }
                    if dragID != nil, !snapGuides.isEmpty {
                        ModulaSnapGuideOverlay(alignments: snapGuides,
                                               bounds: CGSize(width: max(0, geo.size.width - inset * 2),
                                                              height: grid.contentHeight(rows: shownRows)))
                            .zIndex(9)
                    }
                }
                .padding(.horizontal, inset)
                .padding(.top, isEmbedded ? ModulaSpacing.sm : topClearance + 14)
                .animation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.8), value: widgets)
                if widgets.isEmpty {
                    // Centred in the page, not pinned under the bar.
                    emptyPage
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: max(320, geo.size.height - topClearance - bottomClearance - 28))
                }
                Color.clear.frame(height: bottomClearance)
            }
            .scrollIndicators(.hidden)
            .modifier(BoardEmbeddedBottomMargin(isEmbedded: isEmbedded, metrics: shellChromeMetrics))
            .onScrollGeometryChange(for: CGFloat.self) { geo in
                BoardTopBlurPolicy.quantisedOffset(geo.contentOffset.y + geo.contentInsets.top)
            } action: { _, offset in
                // Only the visible page drives the top blur.
                if index == page { topScroll = offset }
            }
            // No system soft edge here: ModulaEdgeBlur draws both Board edges (one component, no double blur).
            .modulaCustomScrollEdge([.top, .bottom])
            .scrollDismissesKeyboard(.interactively)
            .scrollDisabled(dragID != nil)
            .contentShape(Rectangle())
            // Tap empty space to finish editing, like the Home Screen.
            .onTapGesture { if editing && dragID == nil { stopEditing() } }
            .onLongPressGesture(minimumDuration: 0.5) { startEditing() }
        }
    }

    /// Edit mode's dashed next slot. Quiet, and only ever a door to the
    /// gallery: it adds nothing by existing.
    private var addSlotButton: some View {
        Button { showsGallery = true } label: {
            VStack(spacing: 8) {
                Image(systemName: "plus").font(.title3.weight(.semibold))
                Text("Add Widget").font(.subheadline.weight(.semibold))
            }
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background {
                RoundedRectangle(cornerRadius: BoardMetrics.radius, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.35),
                                  style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
            }
            .contentShape(RoundedRectangle(cornerRadius: BoardMetrics.radius, style: .continuous))
        }
        .buttonStyle(ModulaPressStyle(scale: 0.97, haptic: nil))
        .accessibilityIdentifier("board.addSlot")
    }

    private func reorderGesture(_ id: String, frame: CGRect, frames: [String: CGRect], pageID: String) -> some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { value in
                guard editing else { return }
                if dragID != id {
                    dragOrigin = frame.origin
                    dragID = id
                    HapticEngine.shared.play(.selection)
                }
                dragTranslation = value.translation
                // Find 479: visible guide first; one light tick per newly
                // entered alignment, direct touch on a phone only. An iPad
                // SwiftUI drag does not say finger or Pencil, so it stays
                // visible-only rather than guessing. Device matrix owed.
                let dragged = CGRect(origin: CGPoint(x: dragOrigin.x + value.translation.width,
                                                     y: dragOrigin.y + value.translation.height),
                                     size: frame.size)
                let guides = ModulaSnapGuides.alignments(
                    dragged: dragged,
                    others: frames.filter { $0.key != id }.map(\.value))
                let input: ModulaSnapInput = UIDevice.current.userInterfaceIdiom == .phone ? .directTouch : .unknown
                if ModulaSnapGuides.shouldTick(previous: Set(snapGuides), current: Set(guides)),
                   ModulaSnapGuides.feedback(for: input) == .lightImpact {
                    HapticEngine.shared.play(.lightImpact)
                }
                snapGuides = guides
                let center = CGPoint(x: dragOrigin.x + value.translation.width + frame.width / 2,
                                     y: dragOrigin.y + value.translation.height + frame.height / 2)
                guard Date().timeIntervalSince(lastSwap) > 0.22,
                      let target = frames.first(where: { $0.key != id && $0.value.insetBy(dx: 10, dy: 10).contains(center) })?.key else { return }
                lastSwap = Date()
                withAnimation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.78)) { store.reorder(id, onto: target, page: pageID) }
                HapticEngine.shared.play(.selection)
            }
            .onEnded { _ in
                guard dragID != nil else { return }
                withAnimation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.8)) {
                    dragID = nil
                    dragTranslation = .zero
                    snapGuides = []
                }
            }
    }

    private func duplicate(_ widget: BoardWidget, page pageID: String) {
        var copy = widget
        copy.id = UUID().uuidString
        HapticEngine.shared.play(.success)
        withAnimation(reduceMotion ? nil : .spring(response: 0.42, dampingFraction: 0.78)) {
            store.mutate { layout in
                guard let p = layout.pages.firstIndex(where: { $0.id == pageID }),
                      let i = layout.pages[p].widgets.firstIndex(where: { $0.id == widget.id }) else { return }
                layout.pages[p].widgets.insert(copy, at: i + 1)
            }
        }
    }

    private func remove(_ id: String) {
        if dragID == id { dragID = nil }
        if configuringID?.id == id { configuringID = nil }
        HapticEngine.shared.play(.warning)
        withAnimation(reduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.82)) { store.remove(id) }
    }

    private var emptyPage: some View {
        VStack(spacing: 14) {
            Image(systemName: "square.grid.2x2").font(.system(size: 40, weight: .semibold)).symbolEffect(.bounce, value: page)
            Text("An empty page").font(.title3.weight(.bold))
            Text("Add clocks, notes, chats, your modula Number and more.").font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button("Add Widget") { showsGallery = true }.buttonStyle(.modulaPrimary)
        }
        .padding(28)
        .modulaGlass(in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        // Round 8: hero glass catches the light and tilts with the iPhone (budgeted by Settings › Effects).
        .modulaGlassShimmer(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .modulaMotionTilt()
        .padding(.horizontal, ModulaLayout.contentInset)
        .modulaAppear()
    }

    private func tapped(_ widget: BoardWidget) {
        guard store.widget(widget.id) != nil else { return }
        if editing {
            configuringID = BoardConfigTarget(id: widget.id)
            return
        }
        HapticEngine.shared.play(.navigation)
        // A paused tile opens its settings, not the main account's
        // surface under another identity; a gated tile does the same,
        // because Remove Widget is the only useful thing on it.
        if widget.kind.isGated || (widget.kind.pausesWhileActing && app.actingActor.isActingAsNonPrimary) {
            configuringID = BoardConfigTarget(id: widget.id)
            return
        }
        switch widget.kind {
        case .messages: app.navigation.push(.messages(.inbox))
        case .callsFavourites: app.navigation.push(.messages(.calls))
        case .modules: app.navigation.push(.productHub(.collection(.installed)))
        case .moliboo: app.navigation.push(.settings(.moliboo))
        case .molibooCare: app.navigation.push(.settings(.moliboo))
        case .drafts: resumeLatestDraft()
        case .trending: app.navigation.push(.discover(.topics))
        case .notifications: app.navigation.open(.activity(.all))
        case .inMail: app.navigation.push(.messages(.inMail(.inbox)))
        case .scheduled: app.navigation.push(.drafts(.root))
        case .stories: app.navigation.open(.stories(.root))
        case .recents: break // its rows are the doors
        case .quickActions, .stopwatch, .focus, .decide, .breathe, .water, .habit, .calculator, .converter, .mood, .tally,
             .greeting, .composer, .connect, .reels: break
        case .nowPlaying, .photos, .nextEvent, .dice, .moonPhase, .month, .weekend, .dayLeft, .weekNumber: break
        default: configuringID = BoardConfigTarget(id: widget.id)
        }
    }

    /// Drafts widget tap: resume the latest draft in its composer (mirrors
    /// DraftsView.continueDraft). No drafts yet -> open the drafts library.
    private func resumeLatestDraft() {
        guard let latest = app.drafts.allPreviews.first else {
            app.navigation.push(.drafts(.root))
            return
        }
        app.drafts.pendingResumeID = latest.id
        switch latest.kind {
        case .post:
            app.navigation.present(.composer(.post))
        case .inMail:
            app.navigation.open(.messages(.inMail(.compose)))
        case .story:
            if app.stories.capabilities.create {
                app.navigation.open(.stories(.create))
            } else {
                app.navigation.push(.drafts(.root))
            }
        }
    }
}

/// Another Board page, as offered by "Move to Page".
struct BoardPageTarget: Identifiable, Hashable, Sendable { let id: String; let name: String }

/// Sheet item that carries only the id, so the sheet re-reads the live widget (or closes if it's gone).
struct BoardConfigTarget: Identifiable, Hashable { let id: String }

struct BoardWidgetTile: View {
    let widget: BoardWidget
    let editing: Bool
    var lifted = false
    var showsLabel = true
    var onTap: () -> Void
    /// Long-press menu's Edit Widget action (opens this widget's settings). Defaults to onTap when unset.
    var onEdit: (() -> Void)? = nil
    var onRemove: () -> Void
    var onLongPress: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var stackIndex = 0
    @State private var stackTouchedAt = Date.distantPast
    @Environment(\.scenePhase) private var tileScenePhase
    var onDuplicate: (() -> Void)? = nil
    var onEditBoard: (() -> Void)? = nil
    /// Other pages this widget can move to ("Move to Page" in the long-press menu).
    var moveTargets: [BoardPageTarget] = []
    var onMoveToPage: ((String) -> Void)? = nil

    var body: some View {
        ZStack {
            // The shadow stays still while the tile rocks: a rotating
            // shadow was half the old jiggle's blur.
            BoardTileShape(size: widget.size)
                .fill(Color.black.opacity(lifted ? 0.30 : 0.12))
                .blur(radius: lifted ? 18 : 6)
                .offset(y: lifted ? 10 : 3)
                .allowsHitTesting(false)
            Group {
            BoardWidgetChrome(size: widget.size, tint: widget.setting("tint", "glass"), tone: BoardTone(kind: widget.kind), ambienceSeed: widget.kind.rawValue, showsShimmer: !editing) {
                if widget.stack.isEmpty {
                    BoardWidgetView(widget: widget)
                } else {
                    let kinds = widget.kinds
                    TabView(selection: $stackIndex) {
                        ForEach(Array(kinds.enumerated()), id: \.offset) { i, kind in
                            BoardWidgetView(widget: widget, kind: kind).tag(i)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                    .overlay(alignment: .trailing) {
                        VStack(spacing: 4) {
                            ForEach(kinds.indices, id: \.self) { i in
                                Capsule().fill(Color.primary.opacity(i == stackIndex ? 0.9 : 0.3)).frame(width: 5, height: i == stackIndex ? 14 : 6)
                            }
                        }
                        .padding(.trailing, 7)
                        .animation(reduceMotion ? nil : .snappy, value: stackIndex)
                    }
                    .onChange(of: kinds.count) { _, count in if stackIndex >= count { stackIndex = 0 } }
                    // Auto-rotate (Edit Widget › Smart Stack): flips every 8 s while visible and not editing; a manual
                    // swipe pauses it for 20 s so it never fights your finger.
                    .simultaneousGesture(DragGesture(minimumDistance: 8).onChanged { _ in stackTouchedAt = Date() })
                    .task(id: "\(widget.setting("rotate", "off"))|\(editing)|\(tileScenePhase == .active)|\(kinds.count)") {
                        guard widget.setting("rotate", "off") == "on", !editing, tileScenePhase == .active, kinds.count > 1 else { return }
                        while !Task.isCancelled {
                            try? await Task.sleep(for: .seconds(8))
                            guard !Task.isCancelled else { return }
                            if Date().timeIntervalSince(stackTouchedAt) < 20 { continue }
                            withAnimation(reduceMotion ? nil : .smooth(duration: 0.5)) { stackIndex = (stackIndex + 1) % kinds.count }
                        }
                    }
                }
            }
            .allowsHitTesting(!editing)
            .scaleEffect(lifted ? 1.06 : 1)
            }
        // Remove badge sits outside the top-left corner, above the content (Home Screen style).
        // Chrome and badge rock together; the shadow and label do not.
        .overlay(alignment: .topLeading) {
            if editing && !lifted {
                Button(action: onRemove) {
                    Image(systemName: "minus")
                        .font(.system(size: 13, weight: .heavy))
                        .foregroundStyle(.black)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(Color(white: 0.92)))
                        .shadow(color: .black.opacity(0.3), radius: 4, y: 2)
                        .frame(width: 44, height: 44)
                        .contentShape(Circle())
                }
                .buttonStyle(ModulaPressStyle(scale: 0.85, haptic: nil))
                .offset(x: -19, y: -19)
                .transition(.scale(scale: 0.2).combined(with: .opacity))
                .accessibilityLabel("Remove \(widget.kind.title)")
                .accessibilityIdentifier("board.remove.\(widget.kind.rawValue)")
            }
        }
        .modifier(BoardJiggle(active: editing && !lifted, seed: widget.id, size: widget.size))
            if showsLabel {
                // Round 19's glass chip, now straddling the bottom edge
                // (half in the gap) instead of taking grid room, and
                // still while the tile rocks.
                BoardWidgetLabel(title: widget.stack.isEmpty ? widget.kind.title : "Smart Stack", height: 16)
                    .opacity(lifted ? 0 : 1)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .offset(y: 8)
                    .allowsHitTesting(false)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { onTap() }
        .modifier(BoardTileMenu(enabled: !editing, onEdit: onEdit ?? onTap, onEditBoard: onEditBoard ?? onLongPress,
                                onDuplicate: onDuplicate, onRemove: onRemove,
                                moveTargets: moveTargets, onMoveToPage: onMoveToPage))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(widget.kind.title)
        .accessibilityHint(editing ? "Opens widget settings. Drag to reorder." : "Long-press to edit the Board")
        .accessibilityAction(named: "Remove") { onRemove() }
        .accessibilityIdentifier("board.widget.\(widget.kind.rawValue)")
    }

}

/// iOS-style long-press menu on a widget (off while jiggling so it can't fight the reorder drag).
struct BoardTileMenu: ViewModifier {
    let enabled: Bool
    let onEdit: () -> Void
    let onEditBoard: () -> Void
    let onDuplicate: (() -> Void)?
    let onRemove: () -> Void
    var moveTargets: [BoardPageTarget] = []
    var onMoveToPage: ((String) -> Void)? = nil

    func body(content: Content) -> some View {
        if enabled {
            content.contextMenu {
                Button("Edit Widget", systemImage: "info.circle") { onEdit() }
                Button("Edit Board", systemImage: "square.grid.2x2") { onEditBoard() }
                if let onDuplicate { Button("Duplicate", systemImage: "plus.square.on.square") { onDuplicate() } }
                if let onMoveToPage, !moveTargets.isEmpty {
                    Menu("Move to Page", systemImage: "rectangle.portrait.and.arrow.right") {
                        ForEach(moveTargets) { target in
                            Button(target.name) { onMoveToPage(target.id) }
                        }
                    }
                }
                Divider()
                Button("Remove Widget", systemImage: "minus.circle", role: .destructive) { onRemove() }
            }
        } else {
            content
        }
    }
}

/// Home Screen jiggle, driven by `BoardJiggleMath`: a 0.40 s rock at up
/// to 60 fps, no drift, a per-widget phase, and a smoothstep envelope in
/// and out — the timeline keeps running for the fade-out, then pauses, so
/// stopping never snaps. Driven by the frame clock rather than a
/// repeat-forever animation, so it cannot leak into other animations.
/// Reduce Motion is still, full stop. No drawing group: the tile is one
/// glass shape and a face, and flattening it would cost the glass.
struct BoardJiggle: ViewModifier {
    let active: Bool
    let seed: String
    let size: BoardWidgetSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var startedAt: Date?
    @State private var stoppedElapsed: Double?
    @State private var running = false

    func body(content: Content) -> some View {
        TimelineView(.animation(minimumInterval: 1 / BoardJiggleMath.framesPerSecond, paused: !running)) { ctx in
            content.rotationEffect(.degrees(angle(at: ctx.date)))
        }
        .onChange(of: active) { _, on in
            if on {
                startedAt = Date()
                stoppedElapsed = nil
                running = !reduceMotion
            } else if let startedAt {
                stoppedElapsed = Date().timeIntervalSince(startedAt)
            }
        }
        .task(id: active) {
            // Let the fade-out finish, then pause the clock.
            guard !active, running else { return }
            try? await Task.sleep(for: .seconds(BoardJiggleMath.envelopeDuration + 0.05))
            guard !Task.isCancelled, !active else { return }
            running = false
            startedAt = nil
            stoppedElapsed = nil
        }
        .onAppear {
            if active {
                startedAt = Date()
                running = !reduceMotion
            }
        }
    }

    private func angle(at date: Date) -> Double {
        guard let startedAt else { return 0 }
        return BoardJiggleMath.angle(size: size, seed: seed,
                                     elapsed: date.timeIntervalSince(startedAt),
                                     stoppedAt: stoppedElapsed, reduceMotion: reduceMotion)
    }
}

/// What is left of the Board wallpaper (2026-12-17): a namespace, not
/// a view. Nothing draws a wallpaper any more -- the picker, the
/// full-bleed backgrounds and the selection are deleted, and the
/// ambience lives inside the tiles (BoardTileTheme). The resolver in
/// BoardWallpaperPicker.swift still resolves a stored name for the
/// tile-theme migration and the tests that pin it, through this one
/// remaining helper.
enum BoardWallpaper {
    /// "mesh.<name>" -> the mesh palette of that name; anything else nil.
    static func meshPalette(_ name: String) -> ModulaMeshPalette? {
        guard name.hasPrefix("mesh.") else { return nil }
        return ModulaMeshPalette(rawValue: String(name.dropFirst(5)))
    }
}

// MARK: Gallery and settings

struct BoardWidgetGallery: View {
    let page: Int
    @Environment(\.dismiss) private var dismiss
    @State private var sizes: [BoardWidgetKind: BoardWidgetSize] = [:]
    /// The size each widget was last picked at, kept across visits —
    /// the gallery used to reset every card to its default each time.
    @AppStorage("board.gallery.sizes.v1") private var sizeMemoryRaw = ""
    @State private var query = ""
    @State private var added: BoardWidgetKind?
    @State private var category: BoardWidgetCategory = .modula
    @Environment(\.accessibilityReduceMotion) private var galleryReduceMotion

    private var kinds: [BoardWidgetKind] {
        BoardGalleryFacts.kinds(category: category, query: query)
    }

    private var categoryBar: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(BoardWidgetCategory.allCases) { c in
                    // Round 32 speed: counts are built once.
                    let count = BoardGalleryFacts.categoryCounts[c] ?? 0
                    Button {
                        // No animation around the list itself: cards
                        // scaling past each other was another ghost.
                        category = c
                        HapticEngine.shared.play(.selection)
                    } label: {
                        Label("\(c.title) \(count)", systemImage: c.symbol)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(category == c ? Color.modulaOnPrimary : Color.primary)
                            .padding(.horizontal, 12).frame(height: 32)
                            .background { if category == c { Capsule().fill(Color.modulaPrimaryFill) } }
                            .modulaGlass(in: Capsule(), interactive: true)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(category == c ? .isSelected : [])
                    .accessibilityIdentifier("board.gallery.category.\(c.rawValue)")
                }
            }
            .padding(.horizontal, ModulaLayout.contentInset)
        }
        .scrollIndicators(.hidden)
        // The row scrolls; a hard clip at the screen edge cut chip
        // labels mid-word ("Productivi…"). The trailing edge fades
        // instead, so a half-seen chip reads as "more this way".
        .mask {
            HStack(spacing: 0) {
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: 28)
            }
        }
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 18) {
                    categoryBar.padding(.horizontal, -ModulaLayout.contentInset)
                        .id("board.gallery.top")
                    let shownKinds = kinds
                    ForEach(shownKinds) { kind in
                        card(kind)
                    }
                    // Round 32: say so when a search finds nothing.
                    if shownKinds.isEmpty {
                        ModulaEmptyState(title: "No widgets match", message: "Try another word.", symbol: "square.dashed")
                            .padding(.top, 24)
                            .accessibilityIdentifier("board.gallery.empty")
                    }
                    if !BoardWidgetRegistry.declared.isEmpty {
                        Text("Module widgets appear here when your modules offer them.").font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, ModulaLayout.contentInset)
                .padding(.bottom, 32)
            }
            // A new category or search starts at the top, never halfway
            // down a list that no longer exists.
            .onChange(of: category) { _, _ in proxy.scrollTo("board.gallery.top", anchor: .top) }
            .onChange(of: query) { _, _ in proxy.scrollTo("board.gallery.top", anchor: .top) }
            }
            // In the bar, always: the default bottom search covered the cards.
            .onAppear { if sizes.isEmpty { sizes = BoardGallerySizeMemory.decode(sizeMemoryRaw) } }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search widgets")
            .navigationTitle("Add Widget")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { MessagesDoneButton { dismiss() } } }
        }
    }

    /// Takes every widget of this kind off the page the gallery is
    /// adding to — the On Board chip's other half.
    private func removeAll(_ kind: BoardWidgetKind) {
        let store = BoardStore.shared
        guard store.layout.pages.indices.contains(page) else { return }
        let ids = store.layout.pages[page].widgets.filter { $0.kinds.contains(kind) }.map(\.id)
        ids.forEach { store.remove($0) }
        if added == kind { added = nil }
    }

    private func card(_ kind: BoardWidgetKind) -> some View {
        let size = sizes[kind] ?? kind.defaultSize
        let preview = BoardWidget(kind: kind, size: size)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: kind.symbol).font(.headline).frame(width: 34, height: 34).modulaGlass(in: Circle())
                VStack(alignment: .leading, spacing: 1) {
                    Text(kind.title).font(.headline)
                    Text(kind.blurb).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                // Round 32: how many of this widget your Board already has.
                let onBoard = BoardGalleryFacts.onBoardCount(kind, in: BoardStore.shared.layout)
                if onBoard > 0 {
                    Label(onBoard == 1 ? "On Board" : "On Board ×\(onBoard)", systemImage: "checkmark")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .fixedSize()
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .modulaGlass(in: Capsule(), interactive: false)
                        .accessibilityIdentifier("board.gallery.onBoard.\(kind.rawValue)")
                    Button {
                        removeAll(kind)
                        HapticEngine.shared.play(.selection)
                    } label: {
                        Text("Remove").font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("board.gallery.remove.\(kind.rawValue)")
                }
            }
            // The shared preview owns the one size animation; the
            // segmented control below lands its selection at once.
            BoardWidgetPreview(widget: preview, maximumHeight: 200)
            ModulaSegmentedControl(segments: kind.sizes.map { .init(id: $0, title: $0.title) },
                                   selection: Binding(get: { size }, set: { newSize in
                                       var updated = sizes
                                       updated[kind] = newSize
                                       sizes = updated
                                       sizeMemoryRaw = BoardGallerySizeMemory.encode(updated)
                                   }),
                                   accessibilityLabel: "\(kind.title) size",
                                   identifier: { "board.gallery.\(kind.rawValue).\($0.rawValue)" })
                .withoutSelectionAnimation()
            Button {
                withAnimation(galleryReduceMotion ? nil : .spring(response: 0.4, dampingFraction: 0.75)) {
                    BoardStore.shared.add(BoardWidget(kind: kind, size: size), page: page)
                    added = kind
                }
                HapticEngine.shared.play(.success)
            } label: {
                Label(added == kind ? "Added" : "Add Widget", systemImage: added == kind ? "checkmark" : "plus")
                    .contentTransition(.symbolEffect(.replace))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.modulaPrimary)
            .accessibilityIdentifier("board.gallery.add.\(kind.rawValue)")
        }
        .padding(14)
        .modulaGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}

struct BoardWidgetSettingsSheet: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppEnvironment.self) private var app: AppEnvironment?
    let widgetID: String
    @Environment(\.dismiss) private var dismiss
    private var store: BoardStore { BoardStore.shared }
    /// Same optional-environment read as BoardWidgetView, so the sheet
    /// and the tile pause on exactly the same condition.
    private var isActingAsNonPrimary: Bool { app?.actingActor.isActingAsNonPrimary == true }

    var body: some View {
        NavigationStack {
            if let widget = store.widget(widgetID) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        // Same stage as the gallery. Nothing here animates
                        // the whole widget: size animates the stage height
                        // alone, style animates the tint alone.
                        BoardWidgetPreview(widget: widget, maximumHeight: 360)
                        group("Size and shape") {
                            ModulaSegmentedControl(segments: widget.kind.sizes.map { .init(id: $0, title: $0.title) },
                                                   selection: Binding(get: { widget.size }, set: { v in var copy = widget; copy.size = v; store.update(copy) }),
                                                   accessibilityLabel: "Size", identifier: { "board.size.\($0.rawValue)" })
                                .withoutSelectionAnimation()
                        }
                        group("Style") {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 12) {
                                    ForEach(BoardTint.allCases) { t in
                                        let on = BoardTint.selected(widget.setting("tint", "glass")) == t
                                        Button {
                                            // No spring around the change: it left
                                            // Glass and Ocean both checked while
                                            // the checkmarks crossed.
                                            set(widget, "tint", t.rawValue)
                                            HapticEngine.shared.play(.selection)
                                        } label: {
                                            VStack(spacing: 6) {
                                                Circle()
                                                    .fill(t.swatch)
                                                    .frame(width: 40, height: 40)
                                                    // The ring alone animates; the check
                                                    // is instant, so one style is ever checked.
                                                    .overlay(Circle().stroke(Color.primary.opacity(on ? 0.9 : 0.15), lineWidth: on ? 2.5 : 1).padding(-3)
                                                        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: on))
                                                    .overlay { if on { Image(systemName: "checkmark").font(.caption.weight(.bold)).foregroundStyle(.white).transition(.identity) } }
                                                Text(t.title).font(.caption2.weight(.semibold)).foregroundStyle(on ? .primary : .secondary)
                                            }
                                            .frame(minWidth: 48)
                                        }
                                        .buttonStyle(ModulaPressStyle(scale: 0.9, haptic: nil))
                                        .accessibilityLabel("\(t.title) style")
                                        .accessibilityAddTraits(on ? .isSelected : [])
                                        .accessibilityIdentifier("board.style.\(t.rawValue)")
                                    }
                                }
                                .padding(.vertical, 4).padding(.horizontal, 2)
                            }
                        }
                        options(widget)
                        group("Smart Stack", footer: "Swipe on the widget to flip between everything in the stack.") {
                            if !widget.stack.isEmpty {
                                Toggle("Rotate automatically", isOn: Binding(get: { widget.setting("rotate", "off") == "on" }, set: { on in
                                    var copy = widget; copy.settings["rotate"] = on ? "on" : "off"; store.update(copy)
                                }))
                                .frame(minHeight: 40)
                                .accessibilityHint("Shows the next widget in the stack every 8 seconds")
                            }
                            ForEach(widget.stack, id: \.self) { kind in
                                HStack {
                                    Label(kind.title, systemImage: kind.symbol)
                                    Spacer()
                                    Button { var copy = widget; copy.stack.removeAll { $0 == kind }; store.update(copy) } label: {
                                        Image(systemName: "minus.circle.fill").font(.title3)
                                    }
                                    .buttonStyle(.plain).accessibilityLabel("Remove \(kind.title) from stack")
                                }
                                .frame(minHeight: 40)
                            }
                            Menu {
                                ForEach(BoardWidgetKind.galleryOrder.filter { !widget.kinds.contains($0) }) { kind in
                                    Button(kind.title, systemImage: kind.symbol) { var copy = widget; copy.stack.append(kind); store.update(copy) }
                                }
                            } label: {
                                Label("Add to Stack", systemImage: "square.stack.3d.up").font(.body.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44)
                            }
                            .buttonStyle(.modulaSecondary)
                        }
                        Button(role: .destructive) {
                            store.remove(widgetID)
                            dismiss()
                        } label: {
                            Label("Remove Widget", systemImage: "trash").frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.modulaSecondary)
                    }
                    .padding(.horizontal, ModulaLayout.contentInset)
                    .padding(.bottom, 28)
                }
                .navigationTitle(widget.kind.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { MessagesDoneButton { dismiss() } } }
            } else {
                ContentUnavailableView("Widget removed", systemImage: "square.dashed")
            }
        }
    }

    @ViewBuilder
    private func options(_ widget: BoardWidget) -> some View {
        switch widget.kind {
        case .clock:
            group("Clock") {
                ModulaSegmentedControl(segments: [.init(id: "analog", title: "Analog"), .init(id: "digital", title: "Digital")],
                                       selection: binding(widget, "style", "analog"), accessibilityLabel: "Clock style", identifier: { "board.clock.\($0)" })
                Toggle("Show seconds", isOn: Binding(get: { widget.setting("seconds", "on") == "on" },
                                                     set: { v in set(widget, "seconds", v ? "on" : "off") }))
                    .frame(minHeight: 44)
            }
        case .worldClock:
            group("Cities", footer: "Up to four. The first one shows on small sizes.") {
                ForEach(Self.cities, id: \.self) { zone in
                    let on = widget.setting("zones", "Europe/London,America/New_York,Asia/Tokyo").split(separator: ",").map(String.init).contains(zone)
                    Toggle(zone.split(separator: "/").last.map { $0.replacingOccurrences(of: "_", with: " ") } ?? zone, isOn: Binding(get: { on }, set: { v in
                        var list = widget.setting("zones", "Europe/London,America/New_York,Asia/Tokyo").split(separator: ",").map(String.init)
                        if v { if list.count < 4 { list.append(zone) } } else { list.removeAll { $0 == zone } }
                        set(widget, "zones", list.joined(separator: ","))
                    }))
                    .frame(minHeight: 40)
                }
            }
        case .notes:
            group("Note") {
                TextField("Write something", text: binding(widget, "text", ""), axis: .vertical)
                    .lineLimit(3...8)
                    .padding(12)
                    .modulaGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        case .countdown:
            group("Countdown", footer: BoardISO.date(widget.setting("date", "")) == nil
                  ? "No date chosen yet, so the widget counts down to nothing." : nil) {
                TextField("What are you counting down to?", text: binding(widget, "title", ""))
                    .padding(12).modulaGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                DatePicker("Date", selection: Binding(get: {
                    BoardISO.date(widget.setting("date", "")) ?? Date().addingTimeInterval(86_400 * 7)
                }, set: { d in set(widget, "date", BoardISO.formatter.string(from: d)) }), displayedComponents: .date)
                if BoardISO.date(widget.setting("date", "")) == nil {
                    Button("Count Down to This Date") {
                        set(widget, "date", BoardISO.formatter.string(from: Date().addingTimeInterval(86_400 * 7)))
                    }
                    .buttonStyle(.modulaPrimary)
                }
            }
        case .activity:
            group("Daily goal", footer: "Minutes in modula a day. Counted on this iPhone only, while the app is in front of you.") {
                ModulaSegmentedControl(segments: ["15", "30", "60", "120"].map { .init(id: $0, title: "\($0) min") },
                                       selection: binding(widget, "goal", "30"), accessibilityLabel: "Daily goal", identifier: { "board.activity.goal.\($0)" })
            }
        case .dayHeatmap:
            group("Your Days", footer: "Counted on this iPhone only, from the time modula is in front of you. Never shared, never on your identity, and removed when the account changes. Removing the widget hides it too; the days themselves are the same local count Time in Modula uses.") {
                Toggle("Hide your days", isOn: Binding(get: { widget.setting("hidden", "0") == "1" },
                                                       set: { v in set(widget, "hidden", v ? "1" : "0") }))
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("board.dayHeatmap.hidden")
            }
            // A paused tile deliberately opens these settings, so the
            // fence must hold here too: while acting as another
            // identity the months are neither computed nor shown, only
            // the tile's own paused line. Hide above and Remove Widget
            // below stay available either way.
            if BoardDayHeatmap.monthsInWordsVisible(hidden: widget.setting("hidden", "0") == "1",
                                                    isActingAsNonPrimary: isActingAsNonPrimary) {
                group("The months in words") {
                    let days = BoardStore.shared.dayHeatmap(weeks: 26).flatMap { $0 }
                    let months = BoardDayHeatmap.months(days: days, calendar: .current)
                    if BoardDayHeatmap.activeDays(days) == 0 {
                        Text("No days recorded yet on this iPhone.")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else {
                        ForEach(months) { month in
                            HStack {
                                Text(month.start, format: .dateTime.month(.wide).year())
                                    .font(.subheadline.weight(.semibold))
                                Spacer(minLength: 8)
                                Text("\(month.activeDays) \(month.activeDays == 1 ? "day" : "days") · \(month.minutes) min")
                                    .font(.subheadline).foregroundStyle(.secondary).monospacedDigit()
                            }
                            .frame(minHeight: 32)
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
            } else if isActingAsNonPrimary {
                group("The months in words") {
                    Text("Paused while you're acting as another identity.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        case .focus:
            group("Focus length", footer: "Drag the wheel sideways for any length from 1 to 120 minutes. Every five minutes is marked on the wheel, and the presets stay one tap away.") {
                BoardFocusLengthWheel(minutes: Binding(
                    get: { BoardFocusLength.minutes(stored: widget.setting("minutes", "25")) },
                    set: { set(widget, "minutes", String(BoardFocusLength.clamped($0))) }))
                // The presets this editor has always offered. A length
                // chosen on the wheel that is not one of them simply
                // leaves the row unselected; tapping one still lands
                // on it exactly.
                ModulaSegmentedControl(segments: BoardFocusLength.presets.map { .init(id: String($0), title: "\($0) min") },
                                       selection: binding(widget, "minutes", "25"), accessibilityLabel: "Focus length presets", identifier: { "board.focus.\($0)" })
            }
        case .water:
            group("Daily goal") {
                ModulaSegmentedControl(segments: ["6", "8", "10", "12"].map { .init(id: $0, title: "\($0) glasses") },
                                       selection: binding(widget, "goal", "8"), accessibilityLabel: "Water goal", identifier: { "board.water.\($0)" })
            }
        case .habit:
            group("Habit") {
                TextField("What do you want to do daily?", text: binding(widget, "title", "Read 10 pages"))
                    .padding(12).modulaGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        case .sticky:
            group("Sticky note") {
                TextField("Write something", text: binding(widget, "text", ""), axis: .vertical)
                    .lineLimit(2...6)
                    .padding(12).modulaGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                ModulaSegmentedControl(segments: BoardStickyPaper.allCases.map { .init(id: $0.rawValue, title: $0.title) },
                                       selection: binding(widget, "paper", "lemon"), accessibilityLabel: "Paper colour", identifier: { "board.sticky.\($0)" })
            }
        case .checklist:
            group("Checklist") {
                TextField("One thing per line (up to five)", text: binding(widget, "items", ""), axis: .vertical)
                    .lineLimit(3...6)
                    .padding(12).modulaGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                ModulaSegmentedControl(segments: [.init(id: "1", title: "Clear each morning"), .init(id: "0", title: "Keep ticks")],
                                       selection: binding(widget, "daily", "1"), accessibilityLabel: "When ticks clear", identifier: { "board.checklist.daily.\($0)" })
            }
        case .daysSince:
            group("Days since") {
                TextField("What are you counting from?", text: binding(widget, "title", "Since"))
                    .padding(12).modulaGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                DatePicker("Start date", selection: Binding(get: {
                    BoardISO.date(widget.setting("date", "")) ?? Date()
                }, set: { d in set(widget, "date", BoardISO.formatter.string(from: d)) }), in: ...Date(), displayedComponents: .date)
            }
        case .dayLeft:
            group("Your day") {
                ModulaSegmentedControl(segments: ["6", "7", "8", "9"].map { .init(id: $0, title: "From \($0)") },
                                       selection: binding(widget, "start", "7"), accessibilityLabel: "Day starts", identifier: { "board.day.start.\($0)" })
                ModulaSegmentedControl(segments: ["21", "22", "23", "24"].map { .init(id: $0, title: $0 == "24" ? "To midnight" : "To \($0)") },
                                       selection: binding(widget, "end", "23"), accessibilityLabel: "Day ends", identifier: { "board.day.end.\($0)" })
            }
        case .tally:
            group("What are you counting?") {
                TextField("Tally", text: binding(widget, "title", "Tally"))
                    .padding(12).modulaGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        case .converter:
            group("Units") {
                ModulaSegmentedControl(segments: BoardUnitCategory.allCases.map { .init(id: $0.rawValue, title: $0.title) },
                                       selection: binding(widget, "category", "length"), accessibilityLabel: "Unit type", identifier: { "board.converter.\($0)" })
            }
        case .photoFrame:
            group("Photo") {
                BoardPhotoPickerButton(widgetID: widget.id)
            }
        case .decide:
            group("Decide") {
                ModulaSegmentedControl(segments: [.init(id: "coin", title: "Coin"), .init(id: "dice", title: "Dice"), .init(id: "yesno", title: "Yes / No")],
                                       selection: binding(widget, "mode", "coin"), accessibilityLabel: "Decide mode", identifier: { "board.decide.\($0)" })
            }
        default:
            if widget.kind.isGated {
                group(widget.kind.title) {
                    Text(widget.kind == .weather
                         ? "modula has no weather service, so this widget cannot show a forecast. It is no longer offered in the gallery; remove it below."
                         : "No modula Number has been issued to you, so there is no number to show. It is no longer offered in the gallery; remove it below.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        }
    }

    private static let cities = ["Europe/London", "Europe/Paris", "Europe/Bucharest", "America/New_York", "America/Los_Angeles", "Asia/Dubai", "Asia/Tokyo", "Australia/Sydney"]

    private func binding(_ widget: BoardWidget, _ key: String, _ fallback: String) -> Binding<String> {
        Binding(get: { widget.setting(key, fallback) }, set: { set(widget, key, $0) })
    }

    private func set(_ widget: BoardWidget, _ key: String, _ value: String) {
        var copy = widget
        copy.settings[key] = value
        store.update(copy)
    }

    private func group(_ title: String, footer: String? = nil, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.headline)
            VStack(alignment: .leading, spacing: 10) { content() }
                .padding(14)
                .modulaGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            if let footer { Text(footer).font(.caption).foregroundStyle(.secondary) }
        }
    }
}

/// What Home's Board rail shows, as numbers. Every size, from every
/// page, in Board order: the old rail took small and circle widgets from
/// the first page only, so a Board of medium widgets read "Set up your
/// Board" in Andrei's video while the Board itself was full.
enum BoardRailFacts {
    static let height: CGFloat = 132
    static let maximumWidth: CGFloat = 264

    static func widgets(in layout: BoardLayout, limit: Int = 6) -> [BoardWidget] {
        Array(layout.pages.flatMap(\.widgets).prefix(limit))
    }

    static func total(in layout: BoardLayout) -> Int {
        layout.pages.reduce(0) { $0 + $1.widgets.count }
    }

    /// The design canvas fitted into the rail, never stretched: a medium
    /// stays wide, a pill stays a pill, a large stays square.
    static func frame(_ size: BoardWidgetSize) -> CGSize {
        BoardPreviewGeometry.fitted(size, availableWidth: maximumWidth, maximumHeight: height)
    }
}

/// Home strip: the first few Board widgets as a horizontal rail (Edit Home › Board).
struct HomeBoardRail: View {
    @Environment(AppEnvironment.self) private var app
    var body: some View {
        let layout = BoardStore.shared.layout
        let widgets = BoardRailFacts.widgets(in: layout)
        let total = BoardRailFacts.total(in: layout)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Board").font(.headline)
                if total > 0 {
                    Text(total == 1 ? "1 widget" : "\(total) widgets")
                        .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Open") { NotificationCenter.default.post(name: .modulaHomeShowBoard, object: nil); HapticEngine.shared.play(.navigation) }
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(widgets) { widget in
                        let fitted = BoardRailFacts.frame(widget.size)
                        BoardWidgetChrome(size: widget.size, tint: widget.setting("tint", "glass"), ambienceSeed: widget.kind.rawValue) { BoardWidgetView(widget: widget) }
                            .frame(width: fitted.width, height: fitted.height)
                            // A preview, not a second Board: the tile's own
                            // buttons and gestures stay off, and any tap
                            // opens the Board itself.
                            .allowsHitTesting(false)
                            .frame(height: BoardRailFacts.height)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                NotificationCenter.default.post(name: .modulaHomeShowBoard, object: nil)
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(widget.kind.title)
                            .accessibilityHint("Opens the Board")
                            .accessibilityAddTraits(.isButton)
                    }
                    if widgets.isEmpty {
                        Button { NotificationCenter.default.post(name: .modulaHomeShowBoard, object: nil) } label: {
                            Label("Set up your Board", systemImage: "square.grid.2x2").font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 16).frame(height: 44)
                        }
                        .buttonStyle(.plain).modulaGlass(in: Capsule(), interactive: true)
                    }
                }
                .scrollTargetLayout()
            }
            .modulaHorizontalRail()
            // Clipped at the content margins, not the screen edge
            // (2026-12-17 video): scrollClipDisabled let the second
            // widget run past the trailing margin and read as cut
            // off by the phone. Now the rail is a rail, a whole
            // first widget and an honest peek of the next, and it
            // settles widget by widget.
            .scrollTargetBehavior(.viewAligned)
        }
        .accessibilityIdentifier("home.board")
    }
}

// MARK: - Developer › Call Screens (t240u): mock previews of every call state. No real calls.

enum CallPreviewState: String, CaseIterable, Identifiable {
    case incomingVoice, incomingVideo, banner, outgoingRinging, connecting, activeVoice, activeVideo, reconnecting, onHold, ended, missed, declined
    var id: Self { self }
    var title: String {
        switch self {
        case .incomingVoice: "Incoming voice (full screen)"
        case .incomingVideo: "Incoming video (full screen)"
        case .banner: "Incoming call banner"
        case .outgoingRinging: "Outgoing, ringing"
        case .connecting: "Connecting"
        case .activeVoice: "Voice call, active"
        case .activeVideo: "Video call, active"
        case .reconnecting: "Reconnecting"
        case .onHold: "On hold"
        case .ended: "Call ended"
        case .missed: "Missed call"
        case .declined: "Declined"
        }
    }
    var symbol: String {
        switch self {
        case .incomingVoice, .outgoingRinging: "phone.arrow.down.left"
        case .incomingVideo, .activeVideo: "video.fill"
        case .banner: "rectangle.topthird.inset.filled"
        case .connecting, .reconnecting: "antenna.radiowaves.left.and.right"
        case .activeVoice: "phone.fill"
        case .onHold: "pause.circle.fill"
        case .ended, .declined: "phone.down.fill"
        case .missed: "phone.badge.waveform"
        }
    }
}

struct CallScreensGallery: View {
    @State private var preview: CallPreviewState?

    var body: some View {
        List {
            Section {
                ForEach(CallPreviewState.allCases) { state in
                    Button { preview = state } label: {
                        Label(state.title, systemImage: state.symbol).foregroundStyle(.primary)
                    }
                    .accessibilityIdentifier("developer.calls.\(state.rawValue)")
                }
            } footer: {
                Text("Mock data only. Nothing here rings anyone, opens CallKit or touches the network.")
            }
        }
        .navigationTitle("Call Screens")
        .fullScreenCover(item: $preview) { state in CallScreenPreview(initial: state) }
    }
}

/// A self-contained replica of the call UI driven by mock state, with a state switcher on top.
struct CallScreenPreview: View {
    let initial: CallPreviewState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var state: CallPreviewState = .incomingVoice
    @State private var muted = false
    @State private var speaker = false
    @State private var camera = true
    @State private var pulse = false
    @State private var started = Date()
    /// Tap the bars in an active state to cycle good → fair → weak (the real screen reads WebRTC stats).
    @State private var demoQuality: CallLinkQuality = .good

    private let party = CallParty(id: "preview", handle: "sophia.chen", displayName: "Sophia Chen", avatarURL: nil)

    var body: some View {
        ZStack {
            backdrop.ignoresSafeArea()
            if state == .banner {
                bannerScene
            } else {
                VStack(spacing: 0) {
                    topBar
                    if state != .activeVideo { identity.padding(.top, 40) }
                    Spacer(minLength: 24)
                    controls.padding(.bottom, 28)
                }
                .padding(.horizontal, 24)
                if state == .activeVideo && camera {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(LinearGradient(colors: [Color(hex: "#3A3F58"), Color(hex: "#20232F")], startPoint: .top, endPoint: .bottom))
                        .overlay(Image(systemName: "person.fill").font(.largeTitle).foregroundStyle(.white.opacity(0.5)))
                        .frame(width: 104, height: 152)
                        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.18)))
                        .shadow(color: .black.opacity(0.35), radius: 12, y: 6)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .padding(.top, 110).padding(.trailing, 16)
                        .transition(.scale.combined(with: .opacity))
                }
            }
        }
        .environment(\.colorScheme, .dark)
        .safeAreaInset(edge: .top) { switcher }
        .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.82), value: state)
        .onAppear {
            state = initial
            started = Date()
            pulse = true
        }
        .accessibilityIdentifier("developer.calls.preview")
    }

    private var switcher: some View {
        HStack(spacing: 10) {
            Button { dismiss() } label: {
                Image(systemName: "xmark").font(.body.weight(.semibold)).frame(width: 40, height: 40)
                    .background(.ultraThinMaterial, in: Circle())
            }
            .accessibilityLabel("Close preview")
            Menu {
                Picker("State", selection: $state) {
                    ForEach(CallPreviewState.allCases) { s in Label(s.title, systemImage: s.symbol).tag(s) }
                }
            } label: {
                Label(state.title, systemImage: "slider.horizontal.3").font(.footnote.weight(.semibold))
                    .padding(.horizontal, 14).frame(height: 40).background(.ultraThinMaterial, in: Capsule())
            }
            Spacer()
            Text("PREVIEW").font(.caption2.weight(.heavy)).padding(.horizontal, 8).padding(.vertical, 4)
                .background(Capsule().fill(.white.opacity(0.18)))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .environment(\.colorScheme, .dark)
    }

    @ViewBuilder
    private var backdrop: some View {
        if state == .activeVideo {
            ZStack {
                LinearGradient(colors: [Color(hex: "#2B3A55"), Color(hex: "#5C4A6E"), Color(hex: "#1D2230")], startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "person.fill").font(.system(size: 160)).foregroundStyle(.white.opacity(0.12))
            }
            .overlay(alignment: .top) { LinearGradient(colors: [.black.opacity(0.55), .clear], startPoint: .top, endPoint: .bottom).frame(height: 180) }
            .overlay(alignment: .bottom) { LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .top, endPoint: .bottom).frame(height: 260) }
        } else if state == .banner {
            SpectralRibbonsView(intensity: 0.6)
        } else {
            ZStack {
                Color.black
                RadialGradient(colors: [Color(hex: "#6A4BFF").opacity(0.35), .clear], center: .top, startRadius: 0, endRadius: 520)
                LinearGradient(colors: [.black.opacity(0.2), .black.opacity(0.75)], startPoint: .top, endPoint: .bottom)
            }
        }
    }

    private var topBar: some View {
        HStack {
            if !isRinging && !isOver {
                Image(systemName: "chevron.down").font(.body.weight(.semibold)).frame(width: 44, height: 44)
                    .background(.ultraThinMaterial, in: Circle())
            }
            Spacer()
            if state == .activeVideo {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(party.name).font(.subheadline.weight(.semibold))
                    status.font(.caption)
                }
            }
        }
        .foregroundStyle(.white)
        .frame(height: 52)
    }

    private var identity: some View {
        VStack(spacing: 14) {
            ZStack {
                // Same ripple component as the real call screen (one component per type).
                CallRingingPulse(active: isRinging, diameter: 112)
                    .frame(width: 112, height: 112)
                ModulaAvatar(initials: party.initials, url: party.avatarURL, size: 112, name: party.name)
                    .overlay(alignment: .bottomTrailing) {
                        if state == .onHold {
                            Image(systemName: "pause.fill").font(.caption.weight(.bold)).foregroundStyle(.black)
                                .frame(width: 30, height: 30).background(Circle().fill(.white)).transition(.scale)
                        }
                    }
            }
            Text(party.name).font(.title2.weight(.semibold))
            status.font(.callout).foregroundStyle(.white.opacity(0.75))
            if state == .activeVoice {
                Button {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) {
                        demoQuality = demoQuality == .good ? .fair : (demoQuality == .fair ? .poor : .good)
                    }
                } label: {
                    CallQualityBadge(quality: demoQuality)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Cycles the preview connection quality")
            }
        }
        .foregroundStyle(.white)
    }

    @ViewBuilder
    private var status: some View {
        switch state {
        case .incomingVoice: Text("Incoming voice call")
        case .incomingVideo: Text("Incoming video call")
        case .banner: Text("Incoming call")
        case .outgoingRinging: Text("Ringing…")
        case .connecting: Text("Connecting…")
        case .reconnecting: HStack(spacing: 6) { ProgressView().tint(.white).controlSize(.small); Text("Reconnecting…") }
        case .onHold: Text("On hold")
        case .ended: Text("Call ended · 4:12")
        case .missed: Text("Missed call")
        case .declined: Text("Declined")
        case .activeVoice, .activeVideo:
            TimelineView(.periodic(from: started, by: 1)) { ctx in
                Text(CallCopy.duration(ms: Int(ctx.date.timeIntervalSince(started) * 1000))).monospacedDigit()
            }
        }
    }

    private var isRinging: Bool { state == .incomingVoice || state == .incomingVideo || state == .outgoingRinging }
    private var isOver: Bool { state == .ended || state == .missed || state == .declined }

    @ViewBuilder
    private var controls: some View {
        if state == .incomingVoice || state == .incomingVideo {
            VStack(spacing: 30) {
                HStack(spacing: 40) {
                    CallControlButton(symbol: "alarm", title: "Remind Me", style: .toggle(false)) {}
                    CallControlButton(symbol: "message.fill", title: "Message", style: .toggle(false)) {}
                }
                HStack(spacing: 72) {
                    CallControlButton(symbol: "phone.down.fill", title: "Decline", style: .destructive) { state = .declined }
                    CallControlButton(symbol: state == .incomingVideo ? "video.fill" : "phone.fill", title: "Accept", style: .accept) {
                        started = Date()
                        state = state == .incomingVideo ? .activeVideo : .activeVoice
                    }
                }
            }
        } else if isOver {
            HStack(spacing: 40) {
                CallControlButton(symbol: "phone.fill", title: "Call Back", style: .accept) { state = .outgoingRinging }
                CallControlButton(symbol: "message.fill", title: "Message", style: .toggle(false)) {}
                CallControlButton(symbol: "xmark", title: "Close", style: .toggle(false)) { dismiss() }
            }
        } else {
            VStack(spacing: 28) {
                HStack(spacing: 22) {
                    CallControlButton(symbol: muted ? "mic.slash.fill" : "mic.fill", title: "Mute", style: .toggle(muted)) { muted.toggle() }
                    CallControlButton(symbol: "speaker.wave.2.fill", title: "Speaker", style: .toggle(speaker)) { speaker.toggle() }
                    if state == .activeVideo {
                        CallControlButton(symbol: camera ? "video.fill" : "video.slash.fill", title: "Camera", style: .toggle(!camera)) { camera.toggle() }
                        CallControlButton(symbol: "arrow.triangle.2.circlepath.camera.fill", title: "Flip", style: .toggle(false)) {}
                    } else {
                        CallControlButton(symbol: state == .onHold ? "play.fill" : "pause.fill", title: state == .onHold ? "Resume" : "Hold",
                                          style: .toggle(state == .onHold)) { state = state == .onHold ? .activeVoice : .onHold }
                    }
                }
                CallControlButton(symbol: "phone.down.fill", title: "End", style: .destructive) { state = .ended }
            }
        }
    }

    /// Lock-screen style banner sliding down over a fake app screen.
    private var bannerScene: some View {
        VStack {
            HStack(spacing: 12) {
                ModulaAvatar(initials: party.initials, url: party.avatarURL, size: 44, name: party.name)
                VStack(alignment: .leading, spacing: 2) {
                    Text(party.name).font(.subheadline.weight(.semibold))
                    Text("modula voice call").font(.caption).foregroundStyle(.white.opacity(0.7))
                }
                Spacer(minLength: 8)
                Button { state = .declined } label: {
                    Image(systemName: "phone.down.fill").foregroundStyle(.white).frame(width: 44, height: 44).background(Circle().fill(Color.red))
                }
                .accessibilityLabel("Decline")
                Button { started = Date(); state = .activeVoice } label: {
                    Image(systemName: "phone.fill").foregroundStyle(.white).frame(width: 44, height: 44).background(Circle().fill(Color.green))
                        .symbolEffect(.wiggle, options: .repeating, isActive: ModulaMotionPolicy.current(systemReduceMotion: reduceMotion).isActive(true))
                }
                .accessibilityLabel("Accept")
            }
            .padding(12)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            .padding(.horizontal, 10)
            .padding(.top, 60)
            .transition(.move(edge: .top).combined(with: .opacity))
            .foregroundStyle(.white)
            Spacer()
        }
    }
}


// MARK: - Board extras (3:30 round): tints, Focus, Decide, Quote

/// Per-widget colour wash under the glass (Edit Widget › Style).
enum BoardTint: String, CaseIterable, Identifiable {
    case glass, graphite, ocean, sunset, forest, rose, lavender
    var id: Self { self }
    var title: String { rawValue.capitalized }
    /// The one style a stored name means; an unknown name is plain glass.
    /// Style rows ask this rather than comparing raw strings, so exactly
    /// one swatch can ever be checked.
    static func selected(_ rawValue: String) -> BoardTint { BoardTint(rawValue: rawValue) ?? .glass }
    private var colors: [Color] {
        switch self {
        case .glass: [.clear, .clear]
        case .graphite: [Color(white: 0.28), Color(white: 0.08)]
        case .ocean: [Color(red: 0.10, green: 0.45, blue: 0.95), Color(red: 0.02, green: 0.18, blue: 0.45)]
        case .sunset: [Color(red: 1.0, green: 0.55, blue: 0.25), Color(red: 0.75, green: 0.15, blue: 0.45)]
        case .forest: [Color(red: 0.20, green: 0.65, blue: 0.40), Color(red: 0.03, green: 0.25, blue: 0.18)]
        case .rose: [Color(red: 1.0, green: 0.55, blue: 0.70), Color(red: 0.60, green: 0.15, blue: 0.35)]
        case .lavender: [Color(red: 0.70, green: 0.58, blue: 1.0), Color(red: 0.30, green: 0.18, blue: 0.60)]
        }
    }
    var swatch: AnyShapeStyle {
        self == .glass
            ? AnyShapeStyle(.ultraThinMaterial)
            : AnyShapeStyle(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
    }
    @ViewBuilder var fill: some View {
        if self != .glass {
            LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing).opacity(0.62)
        }
    }
}

// MARK: - Focus length wheel (find 465)

/// Find 465 — a tactile wheel for a precise value, only where Modula has
/// a real bounded value that benefits from one. That is the Board Focus
/// timer today: its length was four presets and nothing between, while
/// the widget itself has always rendered any minute count. There is no
/// media trim to put a wheel on and no camera value genuinely exposed,
/// so neither gets a decorative one.
///
/// The numbers, kept pure so the feel is unit-tested without a finger:
/// one to 120 minutes (far inside the Live Activity's eight-hour bound),
/// the four presets the editor has always offered, and detents at
/// meaningful units rather than every pixel — a light tick per minute
/// crossed, a firmer one when a five-minute mark or either end is
/// reached, and silence when the value has not changed.
enum BoardFocusLength {
    static let range = 1...120
    static let presets = [10, 25, 45, 60]
    /// Wheel travel per minute. The ticks are drawn at this spacing too,
    /// so the drum never slips under the finger: what moves is what the
    /// finger moved.
    static let pointsPerMinute: CGFloat = 10

    static func clamped(_ minutes: Int) -> Int {
        min(max(minutes, range.lowerBound), range.upperBound)
    }

    /// What a stored setting means: an old preset or a wheel length as
    /// written, an out-of-range number held at the nearest end, and
    /// anything unparseable as the 25 minutes the widget has always
    /// defaulted to — never a crash or a 999-minute timer.
    static func minutes(stored: String) -> Int { clamped(Int(stored) ?? 25) }

    /// Where the drum sits mid-drag, fraction and all. Dragging it left
    /// brings the longer lengths in from the right, as a real drum does,
    /// and it stops at both ends instead of stretching past them.
    static func continuous(start: Int, translation: CGFloat) -> Double {
        min(max(Double(start) - Double(translation / pointsPerMinute), Double(range.lowerBound)),
            Double(range.upperBound))
    }

    static func minutes(start: Int, translation: CGFloat) -> Int {
        clamped(Int(continuous(start: start, translation: translation).rounded()))
    }

    enum Detent: Equatable { case minute, landmark }

    /// The tick a change earns, if any. A fast drag that jumps over a
    /// five-minute mark still feels it; leaving a mark does not repeat
    /// it, and pushing against an end the wheel is already at is silent
    /// because nothing changed.
    static func detent(from: Int, to: Int) -> Detent? {
        guard from != to else { return nil }
        if to == range.lowerBound || to == range.upperBound { return .landmark }
        let crossed = (min(from, to)...max(from, to)).contains { $0 != from && $0 % 5 == 0 }
        return crossed ? .landmark : .minute
    }

    /// The wheel takes sideways drags only. A drag that starts mostly
    /// vertical is the person reaching for the sheet's scroll, so it is
    /// latched out for that touch rather than changing the length on the
    /// way past.
    static func acceptsDrag(translation: CGSize) -> Bool {
        abs(translation.width) >= abs(translation.height)
    }

    /// Only the ticks the drum can actually show, so a drag redraws a
    /// window of the wheel rather than all 120 minutes of it.
    static func visibleMinutes(around continuous: Double, width: CGFloat) -> ClosedRange<Int> {
        let half = Int((width / pointsPerMinute / 2).rounded(.up)) + 1
        let centre = Int(continuous.rounded())
        return clamped(centre - half)...clamped(centre + half)
    }

    static func label(_ minutes: Int) -> String {
        minutes == 1 ? "1 minute" : "\(minutes) minutes"
    }
}

/// The Focus length as a drum you can feel: the exact length in text,
/// a stepper beside it, and the wheel underneath — never the only route
/// to a value. Detents go through `HapticEngine`, so Settings haptics
/// Off silences the wheel with everything else; the drum is never clear
/// glass, and under Reduce Transparency (the system's or Modula's own)
/// the shared glass kit draws it solid and the ticks keep full strength
/// to the edges instead of fading. VoiceOver gets an adjustable control
/// whose value is the exact length, one minute per swipe.
struct BoardFocusLengthWheel: View {
    @Binding var minutes: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var systemReduceTransparency
    @Environment(\.modulaContrastTransparency) private var inAppContrast
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// The length under the finger. A drag writes to the widget once,
    /// when the finger lifts — not on every minute crossed, which would
    /// re-render the sheet's live preview and update a running timer's
    /// Live Activity dozens of times for one choice.
    @State private var draft: Int?
    @State private var dragStart: Int?
    @State private var dragTranslation: CGFloat = 0
    @State private var dragRejected = false

    private var displayed: Int { draft ?? minutes }
    private var solid: Bool { systemReduceTransparency || inAppContrast == .reduceTransparency }
    private var continuous: Double {
        dragStart.map { BoardFocusLength.continuous(start: $0, translation: dragTranslation) }
            ?? Double(displayed)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Beside each other at ordinary sizes; stacked at
            // accessibility sizes, where the exact length needs the
            // whole line rather than wrapping around the stepper.
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    exactText
                    stepper
                }
            } else {
                HStack(spacing: 12) {
                    exactText
                    Spacer(minLength: 8)
                    stepper
                }
            }
            wheel
        }
    }

    private var exactText: some View {
        Text(BoardFocusLength.label(displayed))
            .font(.title2.weight(.bold))
            .monospacedDigit()
            .contentTransition(reduceMotion ? .opacity : .numericText(value: Double(displayed)))
            .accessibilityIdentifier("board.focus.exactLength")
    }

    private var stepper: some View {
        Stepper("Focus length", value: Binding(get: { displayed }, set: { commit($0) }),
                in: BoardFocusLength.range)
            .labelsHidden()
            .frame(minHeight: 44)
            .accessibilityLabel("Focus length")
            .accessibilityValue(BoardFocusLength.label(displayed))
            .accessibilityIdentifier("board.focus.stepper")
    }

    private var wheel: some View {
        GeometryReader { geo in
            ZStack {
                ForEach(BoardFocusLength.visibleMinutes(around: continuous, width: geo.size.width),
                        id: \.self) { minute in
                    tick(minute, width: geo.size.width)
                        .offset(x: CGFloat(Double(minute) - continuous) * BoardFocusLength.pointsPerMinute)
                }
                // The fixed mark the drum turns under.
                Capsule()
                    .fill(Color.primary)
                    .frame(width: 3, height: 40)
                    .offset(y: -9)
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .frame(height: 72)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .modulaGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous),
                     interactive: false, neverClear: true)
        .contentShape(Rectangle())
        .gesture(drag)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Focus length wheel")
        .accessibilityValue(BoardFocusLength.label(displayed))
        .accessibilityHint("Swipe up or down to change by one minute")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: commit(displayed + 1)
            case .decrement: commit(displayed - 1)
            @unknown default: break
            }
        }
        .accessibilityIdentifier("board.focus.wheel")
    }

    private func tick(_ minute: Int, width: CGFloat) -> some View {
        let preset = BoardFocusLength.presets.contains(minute)
        let five = minute % 5 == 0
        let height: CGFloat = preset ? 30 : five ? 24 : 14
        // Ticks settle towards the edges, as a drum curving away would —
        // unless Reduce Transparency asked for full strength throughout.
        let reach = max(1, Double(width / BoardFocusLength.pointsPerMinute / 2))
        let fade = solid ? 1 : max(0.25, 1 - abs(Double(minute) - continuous) / reach * 0.75)
        return ZStack {
            Capsule()
                .fill(Color.primary.opacity((five ? 0.75 : 0.4) * fade))
                .frame(width: five ? 2.5 : 1.5, height: height)
                .offset(y: -27 + height / 2)
            if minute % 10 == 0 {
                Text("\(minute)")
                    .font(.caption2.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .opacity(fade)
                    .lineLimit(1)
                    .fixedSize()
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .offset(y: 20)
            }
        }
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { value in
                if dragStart == nil, !dragRejected {
                    if BoardFocusLength.acceptsDrag(translation: value.translation) {
                        dragStart = displayed
                    } else {
                        dragRejected = true
                    }
                }
                guard let dragStart else { return }
                dragTranslation = value.translation.width
                updateDraft(BoardFocusLength.minutes(start: dragStart, translation: dragTranslation))
            }
            .onEnded { _ in
                // One write for the whole drag, then the drum settles on
                // the minute it was left nearest.
                if let draft { minutes = draft }
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) {
                    draft = nil
                    dragStart = nil
                    dragTranslation = 0
                }
                dragRejected = false
            }
    }

    private func updateDraft(_ next: Int) {
        let next = BoardFocusLength.clamped(next)
        guard next != displayed else { return }
        let old = displayed
        draft = next
        playDetent(from: old, to: next)
    }

    private func commit(_ next: Int) {
        let next = BoardFocusLength.clamped(next)
        guard next != displayed else { return }
        let old = displayed
        minutes = next
        playDetent(from: old, to: next)
    }

    private func playDetent(from old: Int, to next: Int) {
        switch BoardFocusLength.detent(from: old, to: next) {
        case .minute: HapticEngine.shared.play(.selection)
        case .landmark: HapticEngine.shared.play(.dragThreshold)
        case nil: break
        }
    }
}

/// Focus timer: ring + remaining time. State lives in BoardStore (survives edit mode and relaunch).
struct BoardFocusFace: View {
    let size: BoardWidgetSize
    let widgetID: String
    let minutes: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var key: String { "focus.\(widgetID)" }
    private var state: BoardStopwatchState { BoardStore.shared.stopwatch(key) }
    private var length: TimeInterval { TimeInterval(max(1, minutes) * 60) }

    var body: some View {
        TimelineView(.periodic(from: .now, by: state.started == nil ? 60 : 1)) { ctx in
            let used = min(length, state.total(at: ctx.date))
            let remaining = length - used
            let done = remaining <= 0.5
            let progress = used / length
            Group {
                switch BoardFamily(size) {
                case .inline:
                    HStack(spacing: 12) {
                        ring(progress, done: done, width: 6).frame(width: 40, height: 40)
                        Text(done ? "Done" : Self.format(remaining)).font(.system(size: 28, weight: .semibold, design: .rounded)).monospacedDigit()
                            .contentTransition(.numericText(countsDown: true))
                        Spacer(minLength: 0)
                        controls(done: done, d: 44)
                    }
                    .padding(.leading, 22).padding(.trailing, 18)
                case .round, .square:
                    ZStack {
                        ring(progress, done: done, width: 10).padding(size == .circle ? 18 : 16)
                        VStack(spacing: 6) {
                            Text(done ? "Done" : Self.format(remaining)).font(.system(size: 30, weight: .semibold, design: .rounded)).monospacedDigit()
                                .contentTransition(.numericText(countsDown: true))
                                .lineLimit(1).minimumScaleFactor(0.6)
                            HStack(spacing: 10) { controls(done: done, d: 38) }
                        }
                    }
                default:
                    VStack(alignment: .leading, spacing: 10) {
                        BoardFaceHeader(title: "Focus", symbol: "timer", trailing: "\(minutes) min")
                        HStack(spacing: 18) {
                            ring(progress, done: done, width: 12).frame(width: 96, height: 96)
                            VStack(alignment: .leading, spacing: 8) {
                                Text(done ? "Done" : Self.format(remaining)).font(.system(size: 40, weight: .semibold, design: .rounded)).monospacedDigit()
                                    .contentTransition(.numericText(countsDown: true))
                                Text(done ? "Nice work. Take a break." : state.started == nil ? (used > 0 ? "Paused" : "Ready when you are") : "Stay with it")
                                    .font(.system(size: 14)).foregroundStyle(.secondary)
                                HStack(spacing: 10) { controls(done: done, d: 42) }
                            }
                            Spacer(minLength: 0)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(BoardMetrics.padding)
                }
            }
            .animation(reduceMotion ? nil : .smooth(duration: 0.6), value: progress)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Focus timer, \(minutes) minutes")
        // Find 31: keep an existing Live Activity true (length changed,
        // session finished while Modula was closed, or the clock runs out
        // with the Board open). Reconciling never creates one: only the
        // Start/Resume tap below does, so a dismissed activity stays gone.
        .task(id: liveActivityTaskID) {
            FocusLiveActivityController.sync(widgetID: widgetID, state: state, length: length, createIfMissing: false)
            guard let started = state.started else { return }
            let wait = started.addingTimeInterval(length - state.elapsed).timeIntervalSinceNow + 1
            guard wait > 0 else { return }
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled else { return }
            FocusLiveActivityController.sync(widgetID: widgetID, state: BoardStore.shared.stopwatch(key),
                                             length: length, createIfMissing: false)
        }
    }

    private var liveActivityTaskID: String {
        "\(widgetID)|\(minutes)|\(state.started?.timeIntervalSince1970 ?? 0)|\(state.elapsed)"
    }

    private func ring(_ progress: Double, done: Bool, width: CGFloat) -> some View {
        ZStack {
            Circle().stroke(Color.primary.opacity(0.14), lineWidth: width)
            Circle()
                .trim(from: 0, to: max(0.001, progress))
                .stroke(done ? Color.green : Color.primary, style: StrokeStyle(lineWidth: width, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
    }

    @ViewBuilder
    private func controls(done: Bool, d: CGFloat) -> some View {
        let running = state.started != nil && !done
        Button {
            var next = state
            if done { next = BoardStopwatchState() }
            else if let s = next.started { next.elapsed += Date().timeIntervalSince(s); next.started = nil }
            else { next.started = Date() }
            withAnimation(reduceMotion ? nil : .snappy) { BoardStore.shared.setStopwatch(key, next) }
            // Find 31: Start/Resume is the only tap that may create the
            // Live Activity; Pause updates it, restarting a finished
            // session ends it.
            FocusLiveActivityController.sync(widgetID: widgetID, state: next, length: length,
                                             createIfMissing: next.started != nil)
            HapticEngine.shared.play(running ? .selection : .mediumImpact)
        } label: {
            Image(systemName: done ? "arrow.counterclockwise" : running ? "pause.fill" : "play.fill")
                .font(.system(size: d * 0.38, weight: .bold))
                .foregroundStyle(Color.modulaOnPrimary)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: d, height: d)
                .background(Circle().fill(Color.modulaPrimaryFill))
        }
        .buttonStyle(ModulaPressStyle(scale: 0.9, haptic: nil))
        .accessibilityLabel(done ? "Restart" : running ? "Pause" : "Start")
        if !done, state.elapsed > 0 || state.started != nil, size != .circle {
            Button {
                withAnimation(reduceMotion ? nil : .snappy) { BoardStore.shared.setStopwatch(key, BoardStopwatchState()) }
                FocusLiveActivityController.end(widgetID: widgetID)
                HapticEngine.shared.play(.selection)
            } label: {
                Image(systemName: "xmark").font(.system(size: d * 0.32, weight: .bold))
                    .frame(width: d, height: d).background(Circle().fill(Color.primary.opacity(0.14)))
            }
            .buttonStyle(ModulaPressStyle(scale: 0.9, haptic: nil))
            .accessibilityLabel("Reset")
            .transition(.scale.combined(with: .opacity))
        }
    }

    static func format(_ t: TimeInterval) -> String {
        let s = Int(t.rounded(.up))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// Coin, die or yes/no: tap to decide (2D flip/tumble; a crossfade under Reduce Motion).
struct BoardDecideFace: View {
    let size: BoardWidgetSize
    let mode: String
    @State private var result: String?
    @State private var spins = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var options: [String] {
        switch mode {
        case "dice": ["⚀", "⚁", "⚂", "⚃", "⚄", "⚅"]
        case "yesno": ["Yes", "No", "Maybe", "Ask again"]
        default: ["Heads", "Tails"]
        }
    }
    private var title: String { mode == "dice" ? "Roll" : mode == "yesno" ? "Ask" : "Flip" }

    var body: some View {
        Button(action: roll) {
            VStack(spacing: size == .medium ? 10 : 6) {
                if size == .medium { BoardFaceHeader(title: "Decide", symbol: "dice") }
                Spacer(minLength: 0)
                Text(result ?? (mode == "dice" ? "⚅" : mode == "yesno" ? "?" : "🪙"))
                    .font(.system(size: mode == "dice" ? 64 : (result == nil ? 46 : 30), weight: .bold, design: .rounded))
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .rotation3DEffect(.degrees(reduceMotion ? 0 : Double(spins) * 360), axis: mode == "coin" ? (x: 1, y: 0, z: 0) : (x: 0, y: 0, z: 1))
                    .id(result ?? "none")
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
                Text(result == nil ? "Tap to \(title.lowercased())" : "Tap again")
                    .font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(size == .circle ? 26 : BoardMetrics.padding)
            .contentShape(Rectangle())
        }
        .buttonStyle(ModulaPressStyle(scale: 0.96, haptic: nil))
        .accessibilityLabel(result.map { "Result: \($0). Tap to \(title.lowercased()) again" } ?? "\(title)")
    }

    private func roll() {
        HapticEngine.shared.play(.mediumImpact)
        withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.55, dampingFraction: 0.7)) {
            spins += 1
            result = options.randomElement()
        }
    }
}

/// A short line for the day. The list is shared with the Home card, but
/// no author is claimed here: those attributions were never verified,
/// and several of them are the usual internet misattributions.
struct BoardQuoteFace: View {
    let size: BoardWidgetSize
    var body: some View {
        let day = Calendar.current.ordinality(of: .day, in: .year, for: .now) ?? 1
        let q = HomeQuoteCard.quotes[day % HomeQuoteCard.quotes.count]
        let total = Calendar.current.range(of: .day, in: .year, for: .now)?.count ?? 365
        switch BoardFamily(size) {
        case .inline:
            HStack(spacing: 10) {
                Image(systemName: "quote.opening").font(.system(size: 18, weight: .bold)).foregroundStyle(.secondary)
                Text(q.0).font(.system(size: 15, weight: .semibold)).lineLimit(2).minimumScaleFactor(0.7)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 22)
        default:
            VStack(alignment: .leading, spacing: 8) {
                BoardFaceHeader(title: "Daily line", symbol: "quote.opening")
                Text(q.0)
                    .font(.system(size: size == .small ? 16 : size == .medium ? 19 : 26, weight: .semibold, design: .serif))
                    .minimumScaleFactor(0.55)
                    .fixedSize(horizontal: false, vertical: true)
                // The author the Home section's card shows, which the
                // widget used to drop.
                Text(q.1)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                if size == .large || size == .extraLarge {
                    // The section pairs the line with the year so far;
                    // the large widget composes it the same way.
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Label("Year so far", systemImage: "calendar").font(.system(size: 12, weight: .bold))
                            Spacer(minLength: 4)
                            Text("Day \(day) · \(total - day) to go").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary).monospacedDigit()
                        }
                        ProgressView(value: Double(day), total: Double(total)).tint(.primary)
                    }
                }
            }
            .padding(BoardMetrics.padding)
        }
    }
}


/// 2D breathing guide: tap to start a one-minute in-4 / out-6 session.
struct BoardBreatheFace: View {
    let size: BoardWidgetSize
    @State private var startedAt: Date?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private static let cycle: Double = 10, session: Double = 60

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: startedAt == nil)) { ctx in
            let t = startedAt.map { ctx.date.timeIntervalSince($0) } ?? 0
            let running = startedAt != nil && t < Self.session
            let phase = t.truncatingRemainder(dividingBy: Self.cycle)
            let inhale = phase < 4
            // 0…1 breath depth: up over 4 s, down over 6 s.
            let depth = running ? (inhale ? phase / 4 : 1 - (phase - 4) / 6) : 0.35
            let eased = 0.5 - cos(depth * .pi) / 2
            VStack(spacing: 8) {
                if size == .medium || size == .large { BoardFaceHeader(title: "Breathe", symbol: "wind", trailing: running ? "\(Int(Self.session - t))s" : nil) }
                Spacer(minLength: 0)
                ZStack {
                    ForEach(0..<3, id: \.self) { i in
                        Circle()
                            .fill(Color.cyan.opacity(0.22 - Double(i) * 0.05))
                            .scaleEffect(reduceMotion ? 0.8 : 0.45 + eased * (0.45 + Double(i) * 0.12))
                    }
                    Circle().fill(Color.cyan.opacity(0.55)).scaleEffect(reduceMotion ? 0.5 : 0.3 + eased * 0.3)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                Text(running ? (inhale ? "Breathe in" : "Breathe out") : "Tap to breathe")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                    .contentTransition(.opacity)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.4), value: inhale)
                Spacer(minLength: 0)
            }
            .padding(size == .circle ? 24 : BoardMetrics.padding)
            .onChange(of: running) { _, now in
                if !now, startedAt != nil { startedAt = nil; HapticEngine.shared.play(.success) }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture {
            startedAt = startedAt == nil ? Date() : nil
            HapticEngine.shared.play(.selection)
        }
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(startedAt == nil ? "Start a one-minute breathing session" : "Stop breathing session")
    }
}

/// Glasses of water today (on this iPhone; resets at midnight).
struct BoardWaterFace: View {
    let size: BoardWidgetSize
    let widgetID: String
    let goal: Int
    @AppStorage("board.water.v1") private var raw = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var today: String { Self.dayKey(Date()) }
    private var count: Int {
        // raw = "<widgetID>|<day>|<count>;…"
        for entry in raw.split(separator: ";") {
            let p = entry.split(separator: "|")
            if p.count == 3, p[0] == widgetID, p[1] == today { return Int(p[2]) ?? 0 }
        }
        return 0
    }

    var body: some View {
        let n = count, progress = min(1, Double(n) / Double(max(1, goal)))
        Group {
            switch BoardFamily(size) {
            case .inline:
                HStack(spacing: 12) {
                    Image(systemName: "drop.fill").font(.system(size: 22, weight: .semibold)).foregroundStyle(.cyan)
                    Text("\(n)/\(goal)").font(.system(size: 26, weight: .bold, design: .rounded)).monospacedDigit().contentTransition(.numericText(value: Double(n)))
                    ProgressView(value: progress).tint(.cyan)
                    addButton(36)
                }
                .padding(.horizontal, 20)
            default:
                VStack(spacing: 8) {
                    if size == .medium { BoardFaceHeader(title: "Water", symbol: "drop.fill", trailing: "Goal \(goal)") }
                    ZStack(alignment: .bottom) {
                        RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.cyan.opacity(0.12))
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(LinearGradient(colors: [.cyan, .blue], startPoint: .top, endPoint: .bottom))
                            .scaleEffect(x: 1, y: max(0.02, progress), anchor: .bottom)
                        Text("\(n)").font(.system(size: 34, weight: .bold, design: .rounded)).monospacedDigit()
                            .contentTransition(.numericText(value: Double(n)))
                            .frame(maxHeight: .infinity)
                    }
                    .frame(width: size == .medium ? 90 : nil)
                    .frame(maxWidth: .infinity)
                    .animation(reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.7), value: n)
                    HStack {
                        Text(n >= goal ? "Goal met" : "\(goal - n) to go").font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
                        Spacer(minLength: 0)
                        addButton(32)
                    }
                }
                .padding(size == .circle ? 26 : BoardMetrics.padding)
            }
        }
        .contextMenu {
            Button("Undo One", systemImage: "minus.circle") { set(max(0, count - 1)) }
            Button("Reset Today", systemImage: "arrow.counterclockwise") { set(0) }
        }
    }

    private func addButton(_ d: CGFloat) -> some View {
        Button {
            set(count + 1)
            HapticEngine.shared.play(count + 1 == goal ? .success : .lightImpact)
        } label: {
            Image(systemName: "plus").font(.system(size: d * 0.42, weight: .bold))
                .foregroundStyle(Color.modulaOnPrimary)
                .frame(width: d, height: d).background(Circle().fill(Color.modulaPrimaryFill))
        }
        .buttonStyle(ModulaPressStyle(scale: 0.88, haptic: nil))
        .accessibilityLabel("Add a glass of water")
    }

    private func set(_ value: Int) {
        var kept = raw.split(separator: ";").map(String.init).filter { !$0.hasPrefix("\(widgetID)|") }
        kept.append("\(widgetID)|\(today)|\(value)")
        raw = kept.suffix(24).joined(separator: ";")
    }

    private static func dayKey(_ d: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: d)
        return "\(c.year ?? 0)-\(c.month ?? 0)-\(c.day ?? 0)"
    }
}

/// Percent of the year gone, as a ring (or bar on the pill).
struct BoardYearFace: View {
    let size: BoardWidgetSize
    var body: some View {
        TimelineView(.periodic(from: .now, by: 3600)) { ctx in
            let cal = Calendar.current
            let year = cal.component(.year, from: ctx.date)
            let start = cal.date(from: DateComponents(year: year, month: 1, day: 1)) ?? ctx.date
            let end = cal.date(from: DateComponents(year: year + 1, month: 1, day: 1)) ?? ctx.date
            let p = max(0, min(1, ctx.date.timeIntervalSince(start) / end.timeIntervalSince(start)))
            let left = cal.dateComponents([.day], from: ctx.date, to: end).day ?? 0
            let day = cal.ordinality(of: .day, in: .year, for: ctx.date) ?? 1
            let total = cal.range(of: .day, in: .year, for: ctx.date)?.count ?? 365
            switch BoardFamily(size) {
            case .inline:
                HStack(spacing: 12) {
                    Text(String(year)).font(.system(size: 18, weight: .bold, design: .rounded))
                    ProgressView(value: p).tint(.primary)
                    Text("\(Int(p * 100))%").font(.system(size: 18, weight: .semibold, design: .rounded)).monospacedDigit()
                }
                .padding(.horizontal, 22)
            case .round, .square, .tall:
                // Composed, not just a ring: what is left, and which day
                // this is, under the ring — the facts the pill and the
                // wide tile already had room to say.
                VStack(spacing: 6) {
                    ring(p, year: year, diameter: size == .tall ? 110 : 92)
                    Text("\(left) days left").font(.system(size: 16, weight: .semibold, design: .rounded))
                    Text("Day \(day) of \(total)").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary).monospacedDigit()
                }
                .padding(size == .circle ? 22 : BoardMetrics.padding)
            case .wide, .big:
                HStack(spacing: 16) {
                    ring(p, year: year, diameter: size == .medium ? 118 : 132)
                    VStack(alignment: .leading, spacing: 4) {
                        BoardFaceHeader(title: "Year", symbol: "chart.pie.fill")
                        Text("\(left) days left").font(.system(size: 22, weight: .semibold, design: .rounded))
                        Text("Day \(day) of \(total) · \(Int(p * 100))% gone").font(.system(size: 13)).foregroundStyle(.secondary).monospacedDigit()
                    }
                    Spacer(minLength: 0)
                }
                .padding(BoardMetrics.padding)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func ring(_ p: Double, year: Int, diameter: CGFloat) -> some View {
        ZStack {
            Circle().stroke(Color.primary.opacity(0.14), lineWidth: 10)
            Circle().trim(from: 0, to: p).stroke(Color.primary, style: StrokeStyle(lineWidth: 10, lineCap: .round)).rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                Text("\(Int(p * 100))%").font(.system(size: 24, weight: .bold, design: .rounded)).monospacedDigit()
                Text(String(year)).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
            }
        }
        .frame(width: diameter, height: diameter)
    }
}


// MARK: - Speed: shared ISO formatter

/// Speed: the Countdown face built a new `ISO8601DateFormatter` (an ICU-backed object) every time it read its
/// target date — several times per render, every minute, per countdown widget. One shared, thread-safe formatter
/// plus a tiny parse cache replaces those allocations.
enum BoardISO {
    nonisolated(unsafe) static let formatter = ISO8601DateFormatter()
    nonisolated(unsafe) private static var cache: [String: Date] = [:]
    static func date(_ string: String) -> Date? {
        guard !string.isEmpty else { return nil }
        if let hit = cache[string] { return hit }
        guard let d = formatter.date(from: string) else { return nil }
        if cache.count > 32 { cache.removeAll() }
        cache[string] = d
        return d
    }
}

// MARK: - Habit

/// Daily habit: tap to tick today; the last 7 days and the current run. Stored per widget on device.
struct BoardHabitFace: View {
    let size: BoardWidgetSize
    let widgetID: String
    let title: String
    // raw = "<widgetID>|<y-m-d>,<y-m-d>…;…" (last 60 days kept)
    @AppStorage("board.habit.v1") private var raw = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var days: Set<String> {
        for entry in raw.split(separator: ";") where entry.hasPrefix("\(widgetID)|") {
            return Set(entry.dropFirst(widgetID.count + 1).split(separator: ",").map(String.init))
        }
        return []
    }

    static func key(_ d: Date) -> String {
        let c = Calendar.current.dateComponents([.year, .month, .day], from: d)
        return "\(c.year ?? 0)-\(c.month ?? 0)-\(c.day ?? 0)"
    }

    private func streak(_ done: Set<String>, now: Date) -> Int {
        let cal = Calendar.current
        var day = cal.startOfDay(for: now)
        if !done.contains(Self.key(day)) { day = cal.date(byAdding: .day, value: -1, to: day) ?? day }
        var n = 0
        while done.contains(Self.key(day)) {
            n += 1
            guard let prev = cal.date(byAdding: .day, value: -1, to: day) else { break }
            day = prev
        }
        return n
    }

    var body: some View {
        let now = Date()
        let done = days
        let today = done.contains(Self.key(now))
        let run = streak(done, now: now)
        Group {
            switch BoardFamily(size) {
            case .inline:
                HStack(spacing: 12) {
                    tick(today, d: 38)
                    Text(title).font(.system(size: 17, weight: .semibold)).lineLimit(2)
                    Spacer(minLength: 0)
                    Label("\(run)", systemImage: "flame.fill").font(.system(size: 17, weight: .bold, design: .rounded)).monospacedDigit()
                        .foregroundStyle(run > 0 ? .orange : .secondary)
                }
                .padding(.horizontal, 20)
            case .round:
                VStack(spacing: 4) {
                    tick(today, d: 52)
                    Text("\(run) day\(run == 1 ? "" : "s")").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                }
            default:
                VStack(alignment: .leading, spacing: 10) {
                    BoardFaceHeader(title: "Habit", symbol: "checkmark.seal.fill", trailing: run > 0 ? "🔥 \(run)" : nil)
                    Text(title).font(.system(size: size == .medium ? 18 : 15, weight: .semibold)).lineLimit(2)
                    Spacer(minLength: 0)
                    HStack(spacing: size == .medium ? 8 : 4) {
                        ForEach(0..<7, id: \.self) { i in
                            let day = Calendar.current.date(byAdding: .day, value: i - 6, to: now) ?? now
                            let on = done.contains(Self.key(day))
                            Circle().fill(on ? Color.primary : Color.primary.opacity(0.12))
                                .frame(width: size == .medium ? 14 : 10, height: size == .medium ? 14 : 10)
                                .scaleEffect(on && i == 6 ? 1.15 : 1)
                        }
                        Spacer(minLength: 0)
                        tick(today, d: size == .medium ? 40 : 34)
                    }
                }
                .padding(BoardMetrics.padding)
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.6), value: today)
        .accessibilityElement(children: .contain)
    }

    private func tick(_ on: Bool, d: CGFloat) -> some View {
        Button { toggleToday(on) } label: {
            Image(systemName: on ? "checkmark" : "plus")
                .font(.system(size: d * 0.42, weight: .bold))
                .foregroundStyle(on ? Color.modulaOnPrimary : Color.primary)
                .frame(width: d, height: d)
                .background(Circle().fill(on ? AnyShapeStyle(Color.modulaPrimaryFill) : AnyShapeStyle(Color.primary.opacity(0.1))))
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(ModulaPressStyle(scale: 0.88, haptic: nil))
        .accessibilityLabel(on ? "Done today, \(title). Tap to undo" : "Mark \(title) done today")
    }

    private func toggleToday(_ on: Bool) {
        var set = days
        let k = Self.key(Date())
        if on { set.remove(k) } else { set.insert(k) }
        // Keep the last 60 days only.
        let cal = Calendar.current
        let keep = Set((0..<60).compactMap { cal.date(byAdding: .day, value: -$0, to: Date()).map(Self.key) })
        set.formIntersection(keep)
        var entries = raw.split(separator: ";").map(String.init).filter { !$0.hasPrefix("\(widgetID)|") }
        entries.append("\(widgetID)|" + set.sorted().joined(separator: ","))
        raw = entries.joined(separator: ";")
        HapticEngine.shared.play(on ? .lightImpact : .success)
    }
}

// MARK: - Calculator

struct BoardCalculatorFace: View {
    let size: BoardWidgetSize
    @State private var display = "0"
    @State private var stored: Double?
    @State private var op: String?
    @State private var fresh = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let rows: [[String]] = [["C", "±", "%", "÷"], ["7", "8", "9", "×"], ["4", "5", "6", "−"], ["1", "2", "3", "+"], ["0", ".", "⌫", "="]]

    var body: some View {
        VStack(spacing: 8) {
            Text(display)
                .font(.system(size: 40, weight: .light, design: .rounded)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.4)
                .frame(maxWidth: .infinity, alignment: .trailing)
                .contentTransition(.numericText())
                .animation(reduceMotion ? nil : .snappy(duration: 0.15), value: display)
                .textSelection(.enabled)
                .accessibilityLabel("Result \(display)")
            ForEach(Self.rows, id: \.self) { row in
                HStack(spacing: 8) {
                    ForEach(row, id: \.self) { key in
                        Button { press(key) } label: {
                            Text(key).font(.system(size: 20, weight: .medium, design: .rounded))
                                .foregroundStyle(isOp(key) && op == key && fresh ? Color.modulaOnPrimary : Color.primary)
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .background(Capsule().fill(isOp(key) && op == key && fresh ? AnyShapeStyle(Color.modulaPrimaryFill)
                                                                                         : AnyShapeStyle(Color.primary.opacity(isOp(key) || key == "=" ? 0.14 : 0.07))))
                        }
                        .buttonStyle(ModulaPressStyle(scale: 0.9))
                        .accessibilityLabel(Self.spoken(key))
                    }
                }
            }
        }
        .padding(BoardMetrics.padding)
    }

    private func isOp(_ k: String) -> Bool { ["÷", "×", "−", "+"].contains(k) }
    private static func spoken(_ k: String) -> String {
        switch k { case "÷": "divide"; case "×": "multiply"; case "−": "minus"; case "+": "plus"; case "±": "plus minus"
        case "⌫": "delete"; case "C": "clear"; case "%": "percent"; case "=": "equals"; case ".": "point"; default: k }
    }

    private var value: Double { Double(display) ?? 0 }

    private func show(_ v: Double) {
        guard v.isFinite else { display = "Error"; return }
        if v == v.rounded(), abs(v) < 1e15 { display = String(Int64(v)) }
        else { display = String(format: "%.10g", v) }
    }

    private func press(_ k: String) {
        switch k {
        case "0"..."9":
            if fresh || display == "0" || display == "Error" { display = k } else if display.count < 15 { display += k }
            fresh = false
        case ".":
            if fresh || display == "Error" { display = "0."; fresh = false } else if !display.contains(".") { display += "." }
        case "C": display = "0"; stored = nil; op = nil; fresh = true
        case "⌫":
            if !fresh, display.count > 1 { display.removeLast() } else { display = "0"; fresh = true }
        case "±": show(-value)
        case "%": show(value / 100)
        case "=":
            compute(); op = nil; fresh = true
        default:
            if !fresh || stored == nil { compute() }
            stored = value; op = k; fresh = true
        }
    }

    private func compute() {
        guard let a = stored, let op else { return }
        let b = value
        let r: Double
        switch op { case "+": r = a + b; case "−": r = a - b; case "×": r = a * b; default: r = b == 0 ? .nan : a / b }
        show(r)
        stored = r.isFinite ? r : nil
    }
}

// MARK: - Unit converter

enum BoardUnitCategory: String, CaseIterable, Identifiable {
    case length, weight, temperature, volume
    var id: String { rawValue }
    var title: String { switch self { case .length: "Length"; case .weight: "Weight"; case .temperature: "Temp"; case .volume: "Volume" } }
    var units: [(String, Dimension)] {
        switch self {
        case .length: [("km", UnitLength.kilometers), ("mi", UnitLength.miles), ("m", UnitLength.meters), ("ft", UnitLength.feet), ("cm", UnitLength.centimeters), ("in", UnitLength.inches)]
        case .weight: [("kg", UnitMass.kilograms), ("lb", UnitMass.pounds), ("g", UnitMass.grams), ("oz", UnitMass.ounces), ("st", UnitMass.stones)]
        case .temperature: [("°C", UnitTemperature.celsius), ("°F", UnitTemperature.fahrenheit), ("K", UnitTemperature.kelvin)]
        case .volume: [("L", UnitVolume.liters), ("pt", UnitVolume.imperialPints), ("ml", UnitVolume.milliliters), ("gal", UnitVolume.imperialGallons), ("cup", UnitVolume.cups)]
        }
    }
}

struct BoardConverterFace: View {
    let size: BoardWidgetSize
    let category: String
    /// Remembers the chosen pair of units per widget and category (they reset to km → mi on every launch).
    var widgetID: String = ""
    @State private var input = "1"
    @State private var from = 0
    @State private var to = 1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focused: Bool

    private var cat: BoardUnitCategory { BoardUnitCategory(rawValue: category) ?? .length }

    private var result: String {
        let units = cat.units
        guard let v = Double(input.replacingOccurrences(of: ",", with: ".")), units.indices.contains(from), units.indices.contains(to) else { return "—" }
        let out = Measurement(value: v, unit: units[from].1).converted(to: units[to].1).value
        return out.formatted(.number.precision(.significantDigits(1...6)))
    }

    var body: some View {
        let units = cat.units
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                BoardFaceHeader(title: cat.title, symbol: "arrow.left.arrow.right")
                if focused {
                    Button("Done") { focused = false }
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Color.modulaOnPrimary)
                        .padding(.horizontal, 12).frame(height: 28)
                        .background(Capsule().fill(Color.modulaPrimaryFill))
                        .buttonStyle(.plain)
                        .transition(.scale.combined(with: .opacity))
                        .accessibilityIdentifier("board.converter.done")
                }
            }
            .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: focused)
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    TextField("0", text: $input)
                        .keyboardType(.decimalPad).focused($focused)
                        .font(.system(size: 28, weight: .semibold, design: .rounded)).monospacedDigit()
                        .submitLabel(.done)
                        .onSubmit { focused = false }
                        // Keyboard toolbar only while this field is focused, so several converters never stack
                        // duplicate Done buttons; the in-widget Done below works even where the toolbar can't show.
                        .toolbar { if focused { ToolbarItemGroup(placement: .keyboard) { Spacer(); Button("Done") { focused = false } } } }
                        .onChange(of: input) { _, v in
                            let cleaned = String(v.filter { "0123456789.,-".contains($0) }.prefix(12))
                            if cleaned != v { input = cleaned }
                        }
                    unitMenu(units, selection: $from)
                }
                Button {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.7)) { swap(&from, &to) }
                    HapticEngine.shared.play(.selection)
                } label: {
                    Image(systemName: "arrow.left.arrow.right").font(.system(size: 15, weight: .bold))
                        .frame(width: 36, height: 36).background(Circle().fill(Color.primary.opacity(0.1)))
                        .rotationEffect(.degrees(from < to ? 0 : 180))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Swap units")
                VStack(alignment: .trailing, spacing: 4) {
                    Text(result).font(.system(size: 28, weight: .semibold, design: .rounded)).monospacedDigit()
                        .lineLimit(1).minimumScaleFactor(0.5)
                        .contentTransition(.numericText()).animation(reduceMotion ? nil : .snappy(duration: 0.2), value: result)
                        .textSelection(.enabled)
                    unitMenu(units, selection: $to)
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .padding(BoardMetrics.padding)
        .onAppear { restoreUnits() }
        .onChange(of: category) { _, _ in from = 0; to = 1; restoreUnits() }
        .onChange(of: from) { _, _ in saveUnits() }
        .onChange(of: to) { _, _ in saveUnits() }
    }

    nonisolated static func unitsKey(widgetID: String, category: String) -> String { "board.converter.\(widgetID).\(category)" }

    /// "from,to" indices, validated against the category's unit list.
    nonisolated static func decodeUnits(_ raw: String?, count: Int) -> (from: Int, to: Int)? {
        guard let parts = raw?.split(separator: ","), parts.count == 2,
              let f = Int(parts[0]), let t = Int(parts[1]),
              (0..<count).contains(f), (0..<count).contains(t) else { return nil }
        return (f, t)
    }

    private func restoreUnits() {
        guard !widgetID.isEmpty,
              let saved = Self.decodeUnits(UserDefaults.standard.string(forKey: Self.unitsKey(widgetID: widgetID, category: category)), count: cat.units.count)
        else { return }
        if from != saved.from { from = saved.from }
        if to != saved.to { to = saved.to }
    }

    private func saveUnits() {
        guard !widgetID.isEmpty else { return }
        UserDefaults.standard.set("\(from),\(to)", forKey: Self.unitsKey(widgetID: widgetID, category: category))
    }

    private func unitMenu(_ units: [(String, Dimension)], selection: Binding<Int>) -> some View {
        Menu {
            ForEach(units.indices, id: \.self) { i in Button(units[i].0) { selection.wrappedValue = i } }
        } label: {
            HStack(spacing: 3) {
                Text(units.indices.contains(selection.wrappedValue) ? units[selection.wrappedValue].0 : "—")
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .bold))
            }
            .font(.system(size: 14, weight: .semibold)).foregroundStyle(.secondary)
        }
    }
}

// MARK: - Photo frame


/// One library photo per frame, copied (downsampled to 1600 px) into Application Support; decoded off the main
/// thread at display size and cached, so the Board never decodes a full-resolution photo.
enum BoardPhotoStore {
    static let versionKey = "board.photoFrame.v1"
    nonisolated(unsafe) private static let cache = NSCache<NSString, UIImage>()

    static func url(_ id: String) -> URL {
        let dir = URL.applicationSupportDirectory.appendingPathComponent("BoardPhotos", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("\(id).jpg")
    }

    static func downsample(_ data: Data, maxPixels: CGFloat) -> CGImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(src, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: maxPixels,
        ] as CFDictionary)
    }

    static func save(_ data: Data, id: String) async -> Bool {
        await Task.detached(priority: .userInitiated) {
            guard let cg = downsample(data, maxPixels: 1600),
                  let jpeg = UIImage(cgImage: cg).jpegData(compressionQuality: 0.86) else { return false }
            do { try jpeg.write(to: url(id), options: .atomic); return true } catch { return false }
        }.value
    }

    static func image(_ id: String, token: String, maxPixels: CGFloat) async -> UIImage? {
        let key = "\(id)|\(token)|\(Int(maxPixels))" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let img: UIImage? = await Task.detached(priority: .utility) {
            guard let data = try? Data(contentsOf: url(id)), let cg = downsample(data, maxPixels: maxPixels) else { return nil }
            return UIImage(cgImage: cg)
        }.value
        if let img { cache.setObject(img, forKey: key) }
        return img
    }

    static func token(_ raw: String, id: String) -> String? {
        for entry in raw.split(separator: ";") {
            let p = entry.split(separator: "=")
            if p.count == 2, p[0] == id { return String(p[1]) }
        }
        return nil
    }

    static func setToken(_ raw: inout String, id: String) {
        var entries = raw.split(separator: ";").map(String.init).filter { !$0.hasPrefix("\(id)=") }
        entries.append("\(id)=\(Int(Date().timeIntervalSince1970))")
        raw = entries.joined(separator: ";")
    }
}

struct BoardPhotoPickerButton: View {
    let widgetID: String
    @AppStorage(BoardPhotoStore.versionKey) private var raw = ""
    @State private var item: PhotosPickerItem?
    @State private var working = false

    var body: some View {
        PhotosPicker(selection: $item, matching: .images, photoLibrary: .shared()) {
            HStack {
                Image(systemName: "photo.on.rectangle")
                Text(working ? "Adding…" : (BoardPhotoStore.token(raw, id: widgetID) == nil ? "Choose Photo" : "Change Photo"))
                Spacer()
                if working { ProgressView() }
            }
            .font(.body.weight(.semibold)).foregroundStyle(.primary)
            .padding(14)
        }
        // Glass applied outside the picker's nonisolated label closure (Swift 6 region isolation).
        .modulaGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous), interactive: true)
        .disabled(working)
        .onChange(of: item) { _, new in
            guard let new else { return }
            working = true
            Task {
                if let data = try? await new.loadTransferable(type: Data.self), await BoardPhotoStore.save(data, id: widgetID) {
                    BoardPhotoStore.setToken(&raw, id: widgetID)
                    HapticEngine.shared.play(.success)
                } else {
                    HapticEngine.shared.play(.failure)
                }
                working = false
                item = nil
            }
        }
    }
}

struct BoardPhotoFrameFace: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let size: BoardWidgetSize
    let widgetID: String
    @AppStorage(BoardPhotoStore.versionKey) private var raw = ""
    @State private var image: UIImage?
    @Environment(\.displayScale) private var scale

    var body: some View {
        let token = BoardPhotoStore.token(raw, id: widgetID)
        GeometryReader { g in
            ZStack {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                        .frame(width: g.size.width, height: g.size.height).clipped()
                        .transition(.opacity)
                } else if token == nil {
                    VStack(spacing: 6) {
                        Image(systemName: "photo.badge.plus").font(.system(size: 26, weight: .semibold))
                        if size != .circle { Text("Tap to choose a photo").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary) }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.3), value: image != nil)
            .task(id: "\(token ?? "")|\(Int(max(g.size.width, g.size.height)))") {
                guard let token, g.size.width > 0 else { image = nil; return }
                image = await BoardPhotoStore.image(widgetID, token: token, maxPixels: max(g.size.width, g.size.height) * scale)
            }
        }
        .accessibilityLabel(token == nil ? "Photo frame, no photo chosen" : "Photo frame")
    }
}


// MARK: - Widget gallery categories

enum BoardWidgetCategory: String, CaseIterable, Identifiable {
    /// Modula first, and the gallery opens on it: the app's own surfaces
    /// before clocks. "People" is gone — favourites, stories and trending
    /// are Modula surfaces, not a separate drawer.
    case modula, all, time, productivity, wellbeing, fun
    var id: String { rawValue }
    var title: String {
        switch self { case .modula: "modula"; case .all: "All"; case .time: "Time"; case .productivity: "Productivity"; case .wellbeing: "Wellbeing"; case .fun: "Fun" }
    }
    var symbol: String {
        switch self { case .modula: "square.grid.2x2.fill"; case .all: "square.grid.2x2"; case .time: "clock"; case .productivity: "checklist"; case .wellbeing: "heart"; case .fun: "sparkles" }
    }
}

extension BoardWidgetKind {
    var category: BoardWidgetCategory {
        switch self {
        case .notifications, .messages, .inMail, .scheduled, .drafts, .modules,
             .moliboo, .molibooCare, .stories, .recents, .trending,
             .callsFavourites, .quickActions, .activity, .dayHeatmap, .streak, .connectNumber,
             .greeting, .composer, .connect, .reels: .modula
        case .clock, .worldClock, .today, .countdown, .stopwatch, .yearProgress,
             .nextEvent, .month, .weekend, .dayLeft, .weekNumber, .daysSince: .time
        case .notes, .focus, .calculator, .converter, .battery, .tally, .sticky, .checklist: .productivity
        case .breathe, .water, .habit, .mood: .wellbeing
        case .decide, .quote, .photoFrame, .photos, .nowPlaying, .weather, .dice, .moonPhase: .fun
        }
    }
}


/// Board › Wallpaper › Effects: the app-wide Off / Subtle / Full intensity as a menu picker.
struct BoardEffectsMenuPicker: View {
    @AppStorage(ModulaEffectsIntensity.storageKey) private var intensityRaw = ModulaEffectsIntensity.fallback.rawValue

    var body: some View {
        Picker("Effects", selection: Binding(get: { ModulaEffectsIntensity.stored(intensityRaw) }, set: { intensityRaw = $0.rawValue })) {
            ForEach(ModulaEffectsIntensity.allCases) { Text($0.title).tag($0) }
        }
        .accessibilityIdentifier("board.effects")
    }
}
