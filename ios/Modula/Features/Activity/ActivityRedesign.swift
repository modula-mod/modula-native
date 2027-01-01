import SwiftUI
import UIKit

// MARK: - Filter chips

/// Client-side categories over the loaded notifications feed. The API has no
/// per-category query for replies/reposts/Moliboos, so matching happens here.
enum ActivityChip: String, CaseIterable, Identifiable, Hashable {
    case all, mentions, replies, follows, reactions, reposts, modules, moliboos
    var id: Self { self }
    var title: String {
        switch self {
        case .all: "All"; case .mentions: "Mentions"; case .replies: "Replies"
        case .follows: "Follows"; case .reactions: "Reactions"; case .reposts: "Reposts"
        case .modules: "Modules"; case .moliboos: "Moliboos"
        }
    }
    var symbol: String {
        switch self {
        case .all: "bell.fill"; case .mentions: "at"; case .replies: "arrowshape.turn.up.left.fill"
        case .follows: "person.2.fill"; case .reactions: "heart.fill"; case .reposts: "arrow.2.squarepath"
        case .modules: "shippingbox.fill"; case .moliboos: "pawprint.fill"
        }
    }
    func matches(_ event: ActivityEvent) -> Bool {
        switch self {
        case .all: true
        case .mentions: event.kind == .mention
        case .replies: event.kind == .comment
        case .follows: [.follow, .followRequest, .followAccepted].contains(event.kind)
        case .reactions: event.kind == .like || event.kind == .reaction
        case .reposts: event.kind == .repost || event.kind == .share
        case .modules: [.moduleEvent, .moduleUpdate].contains(event.kind)
        case .moliboos: event.kind == .moliboo
        }
    }
}

/// Labelled filter chips (Andrei, 2026-12-18: the old strip read as eight
/// tiny bare icons in one cramped pill — no labels, no counts). Every chip
/// carries its icon AND its name, the selected chip is an accent-tinted
/// Liquid Glass capsule, and a chip's unread count rides inside it as a small numeral.
/// The row scrolls horizontally and the selection auto-centres.
struct ActivityChipBar: View {
    @Binding var selection: ActivityChip
    var unread: [ActivityChip: Int]
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(ActivityChip.allCases) { chip in
                        chipButton(chip)
                    }
                }
                // The content margins line the first and last chips up
                // with the page margin (Andrei, 2026-12-17).
                .padding(.horizontal, ModulaLayout.contentInset)
                .padding(.vertical, 4)
            }
            .onAppear { proxy.scrollTo(selection, anchor: .center) }
            .onChange(of: selection) { _, newValue in
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.3)) {
                    proxy.scrollTo(newValue, anchor: .center)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityLabel("Activity filter")
        .accessibilityIdentifier("activity.chips")
    }

    private func chipButton(_ chip: ActivityChip) -> some View {
        let selected = selection == chip
        let count = chip == .all ? nil : (unread[chip].flatMap { $0 > 0 ? $0 : nil })
        let accent = app.appearance.liveAccent
        return Button {
            selection = chip
            HapticEngine.shared.play(.selection)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: chip.symbol)
                    .font(.caption.weight(.bold))
                Text(chip.title)
                    .font(.subheadline.weight(selected ? .semibold : .regular))
                    .lineLimit(1)
                if let count {
                    Text("\(count)")
                        .font(.caption2.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .padding(.horizontal, 6)
                        .frame(minHeight: 18)
                        .background(Capsule().fill(accent))
                }
            }
            // Liquid Glass pills (Andrei, 2026-12-21: "They should be Liquid
            // Glass"): the shared glass tab recipe — accent-tinted interactive
            // glass with a primary label when selected, plain interactive
            // glass with a secondary label otherwise. Never clear glass, so
            // the labels stay crisp over the edge blur in light and dark.
            .foregroundStyle(selected ? Color.primary : Color.secondary)
            .padding(.horizontal, 13)
            .frame(minHeight: 34)
            .modulaGlass(in: Capsule(), interactive: true,
                         tint: selected ? accent : nil, neverClear: true)
            .contentShape(Capsule())
        }
        .buttonStyle(ModulaPressStyle(scale: 0.95, haptic: nil))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityLabel(count.map { "\(chip.title), \($0) unread" } ?? chip.title)
        .accessibilityIdentifier("activity.chip.\(chip.rawValue)")
    }
}

// MARK: - Grouping

struct ActivityCluster: Identifiable, Hashable {
    let events: [ActivityEvent]
    var id: String { events[0].id }
    var lead: ActivityEvent { events[0] }
    var isRead: Bool { events.allSatisfy(\.isRead) }
    var actors: [ActivityActor] {
        var seen = Set<String>(); var out: [ActivityActor] = []
        for e in events { for a in e.primaryActors where seen.insert(a.id).inserted { out.append(a) } }
        return out
    }
    var thumbnails: [URL] {
        var seen = Set<URL>()
        return events.compactMap(\.preview?.thumbnailURL).filter { seen.insert($0).inserted }
    }
    var who: String {
        let n = actors.map(\.displayName)
        switch n.count {
        case 0: return String(localized: "Someone")
        case 1: return n[0]
        case 2: return "\(n[0]) and \(n[1])"
        default: return "\(n[0]) and \(Self.others(n.count - 1))"
        }
    }
    var isStack: Bool { events.count > 1 }
    /// Round 11: what the group did. Several people commenting reads "commented on your post"
    /// (quoting one person's comment under everyone's names would misattribute it).
    var descriptionText: String {
        if isStack, lead.kind == .comment, actors.count > 1 {
            return String(localized: "commented on your post")
        }
        return lead.descriptionText
    }
    /// The lead priority that positioned this row, stacks included: a
    /// stacked row moves by its lead tier, so it must show and speak the
    /// same tier and recorded reason as a single row.
    var displayedPriority: ActivityPriority? { lead.priority }
    var voiceOver: String {
        let extra = actors.count <= 1 && events.count > 1 ? ", \(events.count) updates" : ""
        let why = displayedPriority.map { " \($0.tier.label). \($0.reason)" } ?? ""
        return "\(who) \(descriptionText)\(extra). \(ActivityRelativeTime.string(from: lead.createdAt)). \(isRead ? "Read" : "Unread").\(why)"
    }
    /// "and 1 other" / "and 4 others".
    static func others(_ count: Int) -> String {
        count == 1 ? String(localized: "1 other") : String(localized: "\(count) others")
    }
    /// A grouped follow cluster opens inline into the individual followers.
    var expandsInline: Bool { isStack && [.follow, .followAccepted].contains(lead.kind) }

    /// Second layer for the other real stacks `build` can make. Follows keep
    /// their established inline list (each person has a Follow back); a single
    /// event, a request, or any kind that never clusters offers nothing, so the
    /// disclosure can never promise updates that are not already loaded.
    var offersSecondLayer: Bool {
        isStack && [.like, .reaction, .repost, .share, .comment].contains(lead.kind)
    }
    /// Same cap as the follower list: a huge stack stays a scannable layer,
    /// and the remainder is stated, never silently dropped.
    static let secondLayerCap = 20
    var secondLayerEvents: [ActivityEvent] { Array(events.prefix(Self.secondLayerCap)) }
    var secondLayerHiddenCount: Int { max(0, events.count - Self.secondLayerCap) }

    private static func groupKey(_ e: ActivityEvent) -> String? {
        let s = e.subject?.id ?? "\(e.destination)"
        switch e.kind {
        case .like, .reaction: return "like|\(s)"
        case .repost: return "repost|\(s)"
        case .share: return "share|\(s)"
        // Round 11: "Alex and 3 others commented on your post".
        case .comment: return "comment|\(s)"
        case .follow, .followAccepted: return "follow"
        default: return nil
        }
    }
    static func build(_ events: [ActivityEvent]) -> [ActivityCluster] {
        var order: [String] = []; var buckets: [String: [ActivityEvent]] = [:]
        for e in events {
            let k = groupKey(e) ?? "single|\(e.id)"
            if buckets[k] == nil { order.append(k) }
            buckets[k, default: []].append(e)
        }
        let clusters = order.compactMap { buckets[$0].map(ActivityCluster.init(events:)) }
        // Find 30: priority by position as well as label. Stable within a
        // tier (server order kept); unlabelled rows keep the normal place.
        return clusters.enumerated().sorted { a, b in
            let ra = a.element.lead.priority?.tier.rank ?? NotificationPriorityTier.standard.rank
            let rb = b.element.lead.priority?.tier.rank ?? NotificationPriorityTier.standard.rank
            return ra == rb ? a.offset < b.offset : ra < rb
        }.map(\.element)
    }
}

// MARK: - Avatars and thumbnails

/// Instagram-style identity block: one avatar, or two offset avatars for a group,
/// or a tinted symbol tile for module/system events. The kind badge sits bottom-trailing.
struct ActivityIdentityBlock: View {
    let actors: [ActivityActor]
    let kind: ActivityEventKind
    var size: CGFloat = 46
    @Environment(AppEnvironment.self) private var app
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let canvas = ModulaPalette.resolve(app.appearance, scheme: colorScheme).canvas
        let style = ActivityKindBadge.style(for: kind, accent: app.appearance.liveAccent)
        ZStack {
            if actors.count >= 2 {
                let small = size * 0.72
                ModulaAvatar(initials: actors[1].initials, url: actors[1].avatarURL, size: small, name: actors[1].displayName)
                    .offset(x: -(size - small) / 2, y: -(size - small) / 2)
                ModulaAvatar(initials: actors[0].initials, url: actors[0].avatarURL, size: small, name: actors[0].displayName)
                    .overlay(Circle().stroke(canvas, lineWidth: 2))
                    .offset(x: (size - small) / 2, y: (size - small) / 2)
            } else if let a = actors.first {
                ModulaAvatar(initials: a.initials, url: a.avatarURL, size: size, name: a.displayName)
            } else {
                Image(systemName: style.symbol)
                    .font(.system(size: size * 0.4, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: size, height: size)
                    .background(
                        RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
                            .fill(LinearGradient(colors: [style.tint, style.tint.opacity(0.7)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    )
            }
        }
        .frame(width: size, height: size)
        .overlay(alignment: .bottomTrailing) {
            if !actors.isEmpty { ActivityKindBadge(kind: kind).offset(x: 4, y: 4) }
        }
        .accessibilityHidden(true)
    }
}

struct ActivityStackedAvatars: View {
    let actors: [ActivityActor]; var size: CGFloat = 40
    @Environment(AppEnvironment.self) private var app
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        let canvas = ModulaPalette.resolve(app.appearance, scheme: colorScheme).canvas
        let shown = Array(actors.prefix(actors.count > 3 ? 2 : 3))
        let extra = actors.count - shown.count
        HStack(spacing: -size * 0.34) {
            ForEach(Array(shown.enumerated()), id: \.element.id) { i, a in
                ModulaAvatar(initials: a.initials, url: a.avatarURL, size: size, name: a.displayName)
                    .overlay(Circle().stroke(canvas, lineWidth: 2)).zIndex(Double(10 - i))
            }
            if extra > 0 {
                Text("+\(extra)").font(.caption2.weight(.bold)).monospacedDigit()
                    .frame(width: size, height: size)
                    .modulaGlass(in: Circle(), interactive: false, tint: app.appearance.liveAccent.opacity(0.18))
                    .overlay(Circle().stroke(canvas, lineWidth: 2))
            }
        }.accessibilityHidden(true)
    }
}

struct ActivityThumbnail: View {
    let url: URL; var side: CGFloat = 46
    var body: some View {
        ModulaRemoteImage(url: url, cacheKey: "activity-thumb:\(url.absoluteString)", maximumPixelSize: 300) { phase in
            switch phase {
            case .success(let image): Image(uiImage: image).resizable().scaledToFill()
            default: Rectangle().fill(Color.primary.opacity(0.08))
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.primary.opacity(0.08), lineWidth: 0.5))
        .accessibilityHidden(true)
    }
}

// MARK: - Inline actions

struct ActivityFollowBackButton: View {
    let actor: ActivityActor
    var compact = false
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var state: Phase = .idle
    enum Phase { case idle, busy, following }
    var body: some View {
        Button {
            guard state == .idle else { return }
            withAnimation(reduceMotion ? nil : .snappy) { state = .busy }
            Task {
                let ok = await app.profile.follow(profileID: actor.id, handle: actor.handle ?? actor.id)
                withAnimation(reduceMotion ? nil : .spring(response: GeneratedDesignContract.Motion.standardDuration, dampingFraction: 0.72)) { state = ok ? .following : .idle }
                if ok { app.navigation.flash("Following \(actor.displayName)", symbol: "person.badge.plus") }
            }
        } label: {
            HStack(spacing: 4) {
                if state == .busy { ProgressView().controlSize(.mini) }
                else if state == .following { Image(systemName: "checkmark").font(.caption2.weight(.bold)).transition(.scale.combined(with: .opacity)) }
                Text(state == .following ? "Following" : "Follow back").font(.footnote.weight(.semibold)).lineLimit(1)
            }
            .padding(.horizontal, compact ? GeneratedDesignContract.Spacing.sm : GeneratedDesignContract.Spacing.md)
            .frame(minHeight: GeneratedDesignContract.Layout.minimumTouchTarget)
            .contentShape(Capsule())
        }
        .buttonStyle(ModulaPressStyle(scale: 0.92, haptic: .lightImpact))
        // Disabled state of the shared CTA renders as an accent outline ("Following" / busy).
        .modulaPrimaryCTA()
        .disabled(state != .idle)
        .accessibilityIdentifier("activity.follow-back")
    }
}

struct ActivityInlineReply: View {
    let postID: String; let parentCommentID: String?; let replyingTo: String; var onDone: () -> Void
    @Environment(AppEnvironment.self) private var app
    @State private var text = ""; @State private var sending = false
    @FocusState private var focused: Bool
    var body: some View {
        let ready = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        HStack(spacing: 8) {
            TextField("Reply to \(replyingTo)…", text: $text, axis: .vertical).lineLimit(1...4).font(.subheadline)
                .focused($focused).padding(.horizontal, 14).padding(.vertical, 9).modulaGlass(in: Capsule(), interactive: true)
                .submitLabel(.send).onSubmit(send)
            ModulaGlassSendButton(ready: ready, busy: sending, size: 38, tint: app.appearance.liveAccent, action: send)
        }
        .onAppear { focused = true }
    }
    private func send() {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty, !sending else { return }
        sending = true
        Task {
            do {
                _ = try await GreenfieldPostRepository(client: app.client).createComment(postID: postID, text: body, parentID: parentCommentID)
                app.posts.adjustReplyCount(postID: postID, delta: 1)
                HapticEngine.shared.play(.success)
                app.navigation.flash("Reply sent", symbol: "arrowshape.turn.up.left.fill")
                text = ""; onDone()
            } catch {
                HapticEngine.shared.play(.failure)
                app.navigation.flash((error as? APIError)?.userFacingMessage ?? "Couldn't send reply", symbol: "exclamationmark.triangle")
            }
            sending = false
        }
    }
}

struct ActivityTypeGroup: Identifiable {
    let chip: ActivityChip
    let clusters: [ActivityCluster]
    var id: ActivityChip { chip }
}

/// "Like back": likes the actor's most recent post through real routes
/// (`GET /v1/profiles/:handle/posts?limit=1` then `POST /v1/posts/:postId/like`).
/// Reciprocity: answering a like with a like is the lowest-effort way to return the gesture.
struct ActivityLikeBackButton: View {
    let actor: ActivityActor
    let handle: String
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase: Phase = .idle
    enum Phase { case idle, busy, liked }
    var body: some View {
        Button {
            guard phase == .idle else { return }
            phase = .busy
            Task { await likeBack() }
        } label: {
            HStack(spacing: 4) {
                if phase == .busy { ProgressView().controlSize(.mini) }
                else { Image(systemName: phase == .liked ? "heart.fill" : "heart").font(.caption.weight(.bold)) }
                Text(phase == .liked ? "Liked" : "Like back").font(.footnote.weight(.semibold)).lineLimit(1)
            }
            .padding(.horizontal, GeneratedDesignContract.Spacing.sm)
            .frame(minHeight: GeneratedDesignContract.Layout.minimumTouchTarget)
            .contentShape(Capsule())
        }
        .buttonStyle(ModulaPressStyle(scale: 0.92, haptic: .lightImpact))
        .modulaPrimaryCTA()
        .disabled(phase != .idle)
        .accessibilityLabel(phase == .liked ? "Liked \(actor.displayName)'s latest post" : "Like \(actor.displayName)'s latest post")
        .accessibilityIdentifier("activity.like-back")
    }

    private func likeBack() async {
        do {
            let path = "/v1/profiles/\(handle.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? handle)/posts?limit=1"
            let page = ProfilePayloadDecoder.postPage(from: try await app.client.json("GET", path: path))
            guard let post = page.items.first else {
                phase = .idle
                app.navigation.flash("\(actor.displayName) hasn't posted yet", symbol: "heart")
                return
            }
            try await GreenfieldPostRepository(client: app.client).like(postID: post.id)
            withAnimation(ModulaSurfaceMotion.animation(reduce: reduceMotion)) { phase = .liked }
            HapticEngine.shared.play(.success)
        } catch {
            phase = .idle
            HapticEngine.shared.play(.failure)
            app.navigation.flash((error as? APIError)?.userFacingMessage ?? "Couldn't like that post", symbol: "exclamationmark.triangle")
        }
    }
}

// MARK: - Compact layout metrics

/// The compact Activity measures (Andrei, 2026-12-17: the screen wasted
/// vertical space — a giant title, tall cards and pill headers meant four
/// items filled the phone). One home for the numbers the views draw with,
/// so tests pin the drawn values: a row's chrome is a smaller avatar plus
/// two small paddings, the section header is a quiet text label, and the
/// grouped-updates disclosure is a text button, not another pill.
enum ActivityLayoutMetrics {
    /// Row avatar (was 46), the headline row's spacing, and the text
    /// column's indent (avatar + spacing) that expanded layers align to.
    static let rowAvatarSize: CGFloat = 40
    static let rowSpacing: CGFloat = 10
    static let rowTextIndent: CGFloat = rowAvatarSize + rowSpacing
    static let rowVerticalPadding: CGFloat = 6
    /// Follow requests entry: a slim row, not a tall card.
    static let requestsAvatarSize: CGFloat = 36
    static let requestsRowVerticalPadding: CGFloat = 8
    /// Section headers: quiet labels with a small fold target.
    static let sectionHeaderMinHeight: CGFloat = 28
    static let sectionHeaderTopSpacing: CGFloat = 14
    static let sectionHeaderFirstTopSpacing: CGFloat = 2
    /// The joined Unread / Group by type control's segment height.
    static let toggleMinHeight: CGFloat = 30
    /// "Show N updates": a compact text button, not a 44 pt glass pill.
    static let expanderMinHeight: CGFloat = 32

    /// Vertical chrome one row adds around its text: the avatar plus the
    /// padding both sides (was 46 + 2 x 10 = 66 before any text).
    static var rowChromeHeight: CGFloat { rowAvatarSize + rowVerticalPadding * 2 }
}

// MARK: - Row

struct ActivityClusterCard: View {
    let cluster: ActivityCluster
    var showRequestActions = false; var busy = false
    var expanded = false
    var onAccept: () -> Void = {}; var onDecline: () -> Void = {}
    var onViewPost: (() -> Void)? = nil
    @Environment(AppEnvironment.self) private var app
    @AppStorage(ModulaPreferences.Key.focusFilterActive) private var focusFilterActive = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var replying = false
    private var lead: ActivityEvent { cluster.lead }
    private var dimmed: Bool {
        guard focusFilterActive, ModulaPreferences.dimsActivityNow else { return false }
        return !(ModulaPreferences.focusAllowsMentions && lead.kind.isMention)
    }
    private var isConversation: Bool { lead.kind == .mention || lead.kind == .comment }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: ActivityLayoutMetrics.rowSpacing) {
                ActivityIdentityBlock(actors: cluster.actors, kind: lead.kind, size: ActivityLayoutMetrics.rowAvatarSize)
                VStack(alignment: .leading, spacing: 3) {
                    // The time is its own view, never a suffix of the
                    // wrapping headline text: as a suffix it split across
                    // lines ("…your post · 2 / wk ago") whenever the names
                    // wrapped (Andrei, 2026-12-18). Fixed-size and
                    // layout-prioritised, it rides the headline's first
                    // line whole, however the names wrap.
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        headline
                            .font(.subheadline)
                            .lineLimit(3)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(ActivityRelativeTime.string(from: lead.createdAt))
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                            .fixedSize(horizontal: true, vertical: false)
                            .layoutPriority(1)
                    }
                    if let t = lead.preview?.text, !t.isEmpty {
                        if isConversation {
                            // Round 34: long previews expand in place instead of cutting off.
                            ActivityPreviewText(text: t)
                        } else if cluster.thumbnails.isEmpty {
                            Text(t).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                        }
                    }
                    if let priority = cluster.displayedPriority {
                        Label {
                            Text("\(priority.tier.label) — \(priority.reason)")
                        } icon: {
                            Image(systemName: priority.tier.symbol)
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("activity.priority.\(lead.id)")
                    }
                    if showRequestActions {
                        ActivityRequestActions(busy: busy, onAccept: onAccept, onDecline: onDecline).padding(.top, 2)
                    } else if isConversation, let postID = replyPostID, !replying {
                        HStack(spacing: 8) {
                            ModulaChip(title: "Reply", selected: true, symbol: "arrowshape.turn.up.left.fill", size: .small) {
                                withAnimation(reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.82)) { replying = true }
                            }
                            ModulaChip(title: "View post", symbol: "arrow.up.right", size: .small) {
                                if let onViewPost { onViewPost() } else { app.navigation.push(.post(postID, .root)) }
                            }
                        }
                        .padding(.top, 2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                trailing
            }
            if replying, let postID = replyPostID {
                ActivityInlineReply(postID: postID, parentCommentID: lead.subject?.kind == .comment ? lead.subject?.id : nil,
                                    replyingTo: cluster.actors.first?.displayName ?? "them",
                                    onDone: { withAnimation(reduceMotion ? nil : .snappy) { replying = false } })
                    .padding(.leading, ActivityLayoutMetrics.rowTextIndent)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .padding(.vertical, ActivityLayoutMetrics.rowVerticalPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        // Round 34: soft wash behind unread rows.
        .background {
            if !cluster.isRead {
                ActivityUnreadWash().transition(.opacity)
            }
        }
        .overlay(alignment: .topLeading) {
            if !cluster.isRead {
                ActivityUnreadIndicator().offset(x: -12, y: 26)
                    // Marking read (one or all) pops the dot away instead of it vanishing.
                    .transition(.scale(scale: 0.2).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.7), value: cluster.isRead)
        .contentShape(Rectangle())
        .opacity(dimmed ? 0.5 : 1)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(cluster.voiceOver)
        .accessibilityIdentifier("activity.row.\(lead.id)")
    }

    /// Names + action only. The time is drawn beside this text as its own
    /// fixed-size view (see the row body), so it can never be torn in half
    /// by the headline wrapping.
    private var headline: Text {
        let names = cluster.actors
        let desc = Text(cluster.descriptionText).foregroundStyle(Color.primary.opacity(0.85))
        let bold = { (s: String) in Text(s).fontWeight(.semibold) }
        switch names.count {
        case 0:
            return Text("\(desc)")
        case 1:
            let suffix = cluster.events.count > 1 ? Text(" · \(cluster.events.count)×").foregroundStyle(.secondary) : Text("")
            return Text("\(bold(names[0].displayName)) \(desc)\(suffix)")
        case 2:
            return Text("\(bold(names[0].displayName)) and \(bold(names[1].displayName)) \(desc)")
        default:
            return Text("\(bold(names[0].displayName)), \(bold(names[1].displayName)) and \(bold(ActivityCluster.others(names.count - 2))) \(desc)")
        }
    }

    @ViewBuilder private var trailing: some View {
        if showRequestActions {
            EmptyView()
        } else if cluster.events.count == 1, lead.kind == .follow, let a = cluster.actors.first {
            ActivityFollowBackButton(actor: a, compact: true)
        } else if cluster.actors.count == 1, lead.kind == .like || lead.kind == .reaction,
                  let a = cluster.actors.first, let handle = a.handle, !handle.isEmpty {
            ActivityLikeBackButton(actor: a, handle: handle)
        } else if cluster.expandsInline {
            Image(systemName: "chevron.down")
                .font(.caption.weight(.bold))
                .foregroundStyle(.secondary)
                .rotationEffect(.degrees(expanded ? 180 : 0))
                .frame(width: 30, height: 30)
                .modulaGlass(in: Circle(), interactive: false)
                .accessibilityHidden(true)
        } else if let u = cluster.thumbnails.first {
            ActivityThumbnail(url: u)
        }
    }

    private var replyPostID: String? {
        if case .post(let id) = lead.destination { return id }
        if lead.subject?.kind == .post { return lead.subject?.id }
        return nil
    }
}

// MARK: - Swipe

struct ActivityHorizontalPan: UIGestureRecognizerRepresentable {
    var onChange: (CGFloat) -> Void; var onEnd: (CGFloat, CGFloat) -> Void
    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }
    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let p = UIPanGestureRecognizer(); p.delegate = context.coordinator; return p
    }
    func handleUIGestureRecognizerAction(_ r: UIPanGestureRecognizer, context: Context) {
        let dx = r.translation(in: r.view).x
        switch r.state {
        case .changed: onChange(dx)
        case .ended: onEnd(dx, r.velocity(in: r.view).x)
        case .cancelled, .failed: onEnd(0, 0)
        default: break
        }
    }
    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let p = g as? UIPanGestureRecognizer else { return true }
            let v = p.velocity(in: p.view)
            if let w = p.view?.window, p.location(in: w).x < 26 { return false }
            return abs(v.x) > abs(v.y) * 1.5
        }
    }
}

/// Swipe right: mark read. Swipe left: mute the person (or remove, for actor-less rows).
struct ActivitySwipeRow<Content: View>: View {
    let isRead: Bool; let onMarkRead: () -> Void; let onDelete: () -> Void
    var deleteTitle = "Mute"; var deleteSymbol = "speaker.slash.fill"
    @ViewBuilder var content: Content
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @State private var offset: CGFloat = 0; @State private var armed = false
    private let threshold: CGFloat = 86
    var body: some View {
        ZStack {
            HStack {
                if offset > 0 { action(isRead ? "checkmark.circle.fill" : "envelope.open.fill", isRead ? "Read" : "Mark read", app.appearance.liveAccent, offset) }
                Spacer(minLength: 0)
                if offset < 0 { action(deleteSymbol, deleteTitle, .orange, -offset) }
            }.padding(.horizontal, 6)
            content.offset(x: offset)
        }
        .gesture(ActivityHorizontalPan(onChange: changed, onEnd: ended))
        .accessibilityAction(named: "Mark as read") { onMarkRead() }
        .accessibilityAction(named: Text(deleteTitle)) { onDelete() }
    }
    private func action(_ symbol: String, _ title: String, _ tint: Color, _ reveal: CGFloat) -> some View {
        let p = min(reveal / threshold, 1)
        return VStack(spacing: 4) {
            Image(systemName: symbol).font(.body.weight(.semibold)).foregroundStyle(.white)
                .frame(width: 42, height: 42)
                .background(Circle().fill(tint))
                .modulaGlass(in: Circle(), interactive: false, tint: tint.opacity(0.5))
                .scaleEffect(armed ? 1.1 : 0.6 + 0.4 * p)
            Text(title).font(.caption2.weight(.semibold)).foregroundStyle(tint)
        }.opacity(Double(p)).animation(ModulaEffectGate.reduceMotion(systemReduceMotion) ? nil : .spring(response: 0.3, dampingFraction: 0.6), value: armed)
    }
    private func changed(_ dx: CGFloat) {
        offset = abs(dx) > threshold ? (dx > 0 ? 1 : -1) * (threshold + (abs(dx) - threshold) * 0.35) : dx
        let now = abs(dx) > threshold
        if now != armed { armed = now; HapticEngine.shared.play(now ? .lightImpact : .selection) }
    }
    private func ended(_ dx: CGFloat, _ v: CGFloat) {
        let calm = ModulaEffectGate.reduceMotion(systemReduceMotion)
        let commit = abs(dx) > threshold || (abs(dx) > 40 && abs(v) > 900)
        if commit && dx < 0 {
            withAnimation(calm ? .easeOut(duration: 0.12) : .easeIn(duration: 0.2)) { offset = -520 }
            HapticEngine.shared.play(.warning)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { onDelete() }
        } else {
            if commit && dx > 0 { onMarkRead(); HapticEngine.shared.play(.confirmation) }
            withAnimation(calm ? .easeOut(duration: 0.15) : .spring(response: 0.38, dampingFraction: 0.76)) { offset = 0 }
        }
        armed = false
    }
}

// MARK: - Requests entry

/// "Follow requests" entry at the top of All, from `GET /v1/profiles/me/follow-requests`.
struct ActivityRequestsEntry: View {
    let requests: [ActivityEvent]
    let action: () -> Void
    @Environment(AppEnvironment.self) private var app
    var body: some View {
        let actors = ActivityCluster(events: requests).actors
        let accent = app.appearance.liveAccent
        Button(action: action) {
            HStack(spacing: 10) {
                ZStack {
                    if actors.isEmpty {
                        Image(systemName: "person.badge.plus").font(.body.weight(.semibold)).foregroundStyle(accent)
                            .frame(width: ActivityLayoutMetrics.requestsAvatarSize, height: ActivityLayoutMetrics.requestsAvatarSize).modulaGlass(in: Circle(), interactive: false, tint: nil)
                    } else {
                        ActivityIdentityBlock(actors: actors, kind: .followRequest, size: ActivityLayoutMetrics.requestsAvatarSize)
                    }
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text("Follow requests").font(.subheadline.weight(.semibold))
                    Text(actors.isEmpty ? "Review who wants to follow you" : ActivityCluster(events: requests).who)
                        .font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 6)
                Text("\(requests.count)")
                    .font(.caption.weight(.bold)).monospacedDigit().foregroundStyle(.white)
                    .padding(.horizontal, 8).frame(minWidth: 22, minHeight: 22)
                    .background(Capsule().fill(accent))
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, ActivityLayoutMetrics.requestsRowVerticalPadding)
            .modulaGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous), interactive: true)
        }
        .buttonStyle(ModulaPressStyle(scale: 0.98, haptic: .navigation))
        .accessibilityLabel("Follow requests, \(requests.count) pending")
        .accessibilityIdentifier("activity.requests-entry")
    }
}

// MARK: - Empty / loading


struct ActivityCardSkeleton: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Capsule().fill(Color.primary.opacity(0.08)).frame(width: 64, height: 14).padding(.vertical, 10)
            ForEach(0..<7, id: \.self) { i in
                HStack(alignment: .top, spacing: 12) {
                    Circle().fill(Color.primary.opacity(0.09)).frame(width: 46, height: 46)
                    VStack(alignment: .leading, spacing: 8) {
                        Capsule().fill(Color.primary.opacity(0.09)).frame(height: 12)
                        Capsule().fill(Color.primary.opacity(0.06)).frame(width: i.isMultiple(of: 2) ? 150 : 100, height: 10)
                    }.padding(.top, 8)
                    Spacer(minLength: 12)
                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.07)).frame(width: 46, height: 46)
                        .opacity(i % 3 == 1 ? 0 : 1)
                }
                .padding(.vertical, 10)
            }
        }
        .modulaShimmer(!ModulaEffectGate.reduceMotion(reduceMotion))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading activity")
        .accessibilityIdentifier("activity.loading")
    }
}

// MARK: - Feed

struct ActivityClusterFeed: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.modulaHeroScope) private var heroScope
    let events: [ActivityEvent]; var mode: ActivityMode
    /// IDs that were unread when the feed loaded; they stay in "New" after being read
    /// so rows don't jump sections under the finger.
    var newIDs: Set<ActivityEventID> = []
    var onOpen: (ActivityEvent) -> Void
    var onMarkRead: ([ActivityEvent]) -> Void
    var onMarkAllRead: (() -> Void)? = nil
    var onDelete: ([ActivityEvent]) -> Void
    var onMute: (ActivityCluster) -> Void = { _ in }
    var onAccept: (ActivityEvent) -> Void; var onDecline: (ActivityEvent) -> Void
    var onLoadMore: () -> Void; var hasMore: Bool; var loadingMore: Bool
    var busyEventID: ActivityEventID? = nil
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Namespace private var rotorNamespace
    @State private var expanded: Set<String> = []
    @State private var foldedSections: Set<ActivityTimelineSection> = []
    /// Timeline (default) or grouped by notification type. Persisted; purely a client-side view of the same feed.
    @AppStorage("activity.groupByType") private var groupByType = false
    /// Round 49: "Unread" chip: only what you haven't seen. Rows that were new when the feed
    /// loaded stay until the next refresh, so reading one doesn't yank it from under your finger.
    @AppStorage("activity.unreadOnly") private var unreadOnly = false
    private var calm: Bool { ModulaEffectGate.reduceMotion(systemReduceMotion) }

    private var feedEvents: [ActivityEvent] {
        unreadOnly ? events.filter { !$0.isRead || newIDs.contains($0.id) } : events
    }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            groupingToggle
            if unreadOnly && feedEvents.isEmpty {
                ModulaEmptyState(title: "You're all caught up", message: "Nothing unread. Turn off Unread to see everything.", symbol: "checkmark.circle",
                                 primaryTitle: "Show All", primaryAction: { unreadOnly = false }, fillsHeight: false)
                    .padding(.top, 24)
                    .accessibilityIdentifier("activity.unread.empty")
            } else if groupByType {
                typeGroupedRows
            } else {
                timelineRows
            }
            loadMoreRow
        }
        .modulaSurfaceAnimation(value: groupByType)
        .modulaSurfaceAnimation(value: unreadOnly)
        // Find 490: rotors over the clusters actually on screen.
        .modifier(ActivityRotorModifier(clusters: displayedClusters, namespace: rotorNamespace))
    }

    /// Exactly the rows the current grouping shows: a folded section
    /// and an unloaded page contribute no rotor entries.
    private var displayedClusters: [ActivityCluster] {
        if unreadOnly && feedEvents.isEmpty { return [] }
        if groupByType { return typeGroups.flatMap(\.clusters) }
        return sections.filter { !foldedSections.contains($0.section) }.flatMap(\.clusters)
    }

    /// Chunking (Miller): one header per type turns a long mixed feed into a few scannable groups.
    private var groupingToggle: some View {
        // Part of the filter area, not a control floating at the right
        // edge (Andrei, 2026-12-18): the two view toggles sit at the
        // leading edge directly under the filter chips, drawn as chips
        // in the same language — a solid accent capsule while on, a
        // quiet capsule while off, so the state reads at a glance.
        HStack(spacing: 8) {
            viewToggle(title: "Unread", symbol: unreadOnly ? "circle.inset.filled" : "circle",
                       isOn: unreadOnly, identifier: "activity.unread-only",
                       hint: "Shows only notifications you haven't read") {
                unreadOnly.toggle()
                HapticEngine.shared.play(.selection)
            }
            viewToggle(title: groupByType ? "Grouped by type" : "Group by type",
                       symbol: groupByType ? "square.stack.3d.up.fill" : "square.stack.3d.up",
                       isOn: groupByType, identifier: "activity.group-by-type") {
                groupByType.toggle()
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 6)
        .padding(.bottom, 2)
    }

    /// One view toggle chip: solid accent with white text while on, a
    /// quiet filled capsule with secondary text while off — the same
    /// on/off language as the filter chips above it.
    private func viewToggle(title: String, symbol: String, isOn: Bool, identifier: String, hint: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.caption.weight(.semibold))
                Text(title).font(.footnote.weight(isOn ? .semibold : .regular)).lineLimit(1)
            }
            // Same Liquid Glass language as the filter chips above.
            .foregroundStyle(isOn ? Color.primary : Color.secondary)
            .padding(.horizontal, 12)
            .frame(minHeight: ActivityLayoutMetrics.toggleMinHeight)
            .modulaGlass(in: Capsule(), interactive: true,
                         tint: isOn ? app.appearance.liveAccent : nil, neverClear: true)
            .contentShape(Capsule())
        }
        .buttonStyle(ModulaPressStyle(scale: 0.95, haptic: nil))
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityHint(hint ?? "")
        .accessibilityIdentifier(identifier)
    }

    /// Round 49 speed: memoised like the timeline sections (expanding a row or a busy spinner no
    /// longer re-buckets and re-clusters the whole feed in grouped mode).
    private var typeGroups: [ActivityTypeGroup] {
        // Batch I: on a cache miss the build closure filtered the feed
        // a second time; sections below already binds its source once.
        let source = feedEvents
        return ActivityTypeGroupsCache.groups(events: source) { buildTypeGroups(source) }
    }

    private func buildTypeGroups(_ events: [ActivityEvent]) -> [ActivityTypeGroup] {
        let chips = ActivityChip.allCases.filter { $0 != .all }
        var buckets: [ActivityChip: [ActivityEvent]] = [:]
        var other: [ActivityEvent] = []
        for e in events {
            if let chip = chips.first(where: { $0.matches(e) }) { buckets[chip, default: []].append(e) } else { other.append(e) }
        }
        var out: [ActivityTypeGroup] = chips.compactMap { chip in
            guard let ev = buckets[chip], !ev.isEmpty else { return nil }
            return ActivityTypeGroup(chip: chip, clusters: ActivityCluster.build(ev))
        }
        if !other.isEmpty { out.append(ActivityTypeGroup(chip: .all, clusters: ActivityCluster.build(other))) }
        return out
    }

    /// Round 18 speed: the groups are built once per pass. Each header used to call `typeGroups` again
    /// (to check whether it was first), re-bucketing and re-clustering the whole feed once per group.
    @ViewBuilder private var typeGroupedRows: some View {
        let groups = typeGroups
        let firstChip = groups.first?.chip
        ForEach(groups) { group in
            HStack(spacing: 6) {
                Image(systemName: group.chip == .all ? "ellipsis.circle.fill" : group.chip.symbol)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(group.chip == .all ? "Other" : group.chip.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text("\(group.clusters.reduce(0) { $0 + $1.events.count })")
                    .font(.caption.weight(.semibold)).monospacedDigit().foregroundStyle(.tertiary)
                Spacer(minLength: 0)
            }
            .padding(.top, group.chip == firstChip ? ActivityLayoutMetrics.sectionHeaderFirstTopSpacing : ActivityLayoutMetrics.sectionHeaderTopSpacing)
            .padding(.bottom, 2)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            ForEach(group.clusters) { cluster in
                row(cluster)
                if cluster.expandsInline && expanded.contains(cluster.id) {
                    expandedFollowers(cluster)
                }
            }
        }
    }

    @ViewBuilder private var timelineRows: some View {
            let all = sections
            let firstSection = all.first?.section
            ActivityDaySummary(events: events)
            ActivityWeekSparkline(events: events)
            ForEach(all, id: \.section) { group in
                sectionHeader(group.section, clusters: group.clusters, isFirst: group.section == firstSection)
                if !foldedSections.contains(group.section) {
                ForEach(group.clusters) { cluster in
                    row(cluster)
                        // Fold/unfold slides rows in from their header instead of popping.
                        .transition(calm ? .opacity : .opacity.combined(with: .offset(y: -8)))
                    if cluster.expandsInline && expanded.contains(cluster.id) {
                        expandedFollowers(cluster)
                    }
                }
                }
            }
    }

    @ViewBuilder private var loadMoreRow: some View {
            if hasMore {
                HStack { Spacer(); if loadingMore { ProgressView() } else { Text("Load more").font(.subheadline.weight(.semibold)) }; Spacer() }
                    .frame(height: 48)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onLoadMore)
                    .accessibilityAddTraits(.isButton)
                    .accessibilityIdentifier("activity.load-more")
                    .onAppear { if !loadingMore { onLoadMore() } }
            }
    }

    private func sectionHeader(_ section: ActivityTimelineSection, clusters: [ActivityCluster], isFirst: Bool) -> some View {
        let unread = clusters.reduce(0) { total, cluster in cluster.events.reduce(total) { $0 + ($1.isRead ? 0 : 1) } }
        return HStack(alignment: .center, spacing: 6) {
            let folded = foldedSections.contains(section)
            Button {
                withAnimation(calm ? nil : .snappy(duration: 0.28)) {
                    if folded { foldedSections.remove(section) } else { foldedSections.insert(section) }
                }
                HapticEngine.shared.play(.selection)
            } label: {
                // A small quiet text label with its count, not a glass
                // dropdown pill (Andrei, 2026-12-17): the tap still folds
                // the section, the context menu below keeps Mark Section
                // as Read and Fold All, and the chevron is the only chrome.
                HStack(spacing: 5) {
                    Text(section.title)
                    Text("\(clusters.reduce(0) { $0 + $1.events.count })")
                        .monospacedDigit()
                        .foregroundStyle(.tertiary)
                    Image(systemName: "chevron.down")
                        .font(.caption2.weight(.bold))
                        .rotationEffect(.degrees(folded ? -90 : 0))
                        .animation(calm ? nil : .spring(response: 0.3, dampingFraction: 0.75), value: folded)
                        .foregroundStyle(.tertiary)
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(minHeight: ActivityLayoutMetrics.sectionHeaderMinHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(ModulaPressStyle(scale: 0.97, haptic: nil))
            // Long-press a section: read it all, or fold/unfold every section at once.
            .contextMenu {
                if unread > 0 {
                    Button("Mark Section as Read", systemImage: "checkmark.circle") {
                        onMarkRead(clusters.flatMap(\.events))
                        HapticEngine.shared.play(.success)
                    }
                }
                Button("Fold All Sections", systemImage: "rectangle.compress.vertical") {
                    withAnimation(calm ? nil : .snappy(duration: 0.3)) { foldedSections = Set(sections.map(\.section)) }
                }
                Button("Unfold All Sections", systemImage: "rectangle.expand.vertical") {
                    withAnimation(calm ? nil : .snappy(duration: 0.3)) { foldedSections = [] }
                }
            }
            .accessibilityLabel(folded ? "\(section.title), folded. Show" : "\(section.title). Fold")
            .accessibilityIdentifier("activity.section.\(section.rawValue)")
            if section == .new, unread > 0 {
                Text("\(unread)")
                    .font(.caption.weight(.bold)).monospacedDigit().foregroundStyle(.white)
                    .padding(.horizontal, 7).frame(minHeight: 20)
                    .background(Capsule().fill(app.appearance.liveAccent))
                    .contentTransition(.numericText(value: Double(unread)))
            }
            Spacer(minLength: 8)
            if section == .new, unread > 0, let onMarkAllRead {
                Button(action: onMarkAllRead) {
                    Label("Mark all read", systemImage: "checkmark.circle.fill")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.primary)
                        .frame(minHeight: ActivityLayoutMetrics.sectionHeaderMinHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("activity.mark-all")
            }
        }
        .padding(.top, isFirst ? ActivityLayoutMetrics.sectionHeaderFirstTopSpacing : ActivityLayoutMetrics.sectionHeaderTopSpacing)
        .padding(.bottom, 2)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private func row(_ cluster: ActivityCluster) -> some View {
        let lead = cluster.lead; let busy = busyEventID == lead.id
        let isOpen = expanded.contains(cluster.id)
        let hasActor = !cluster.actors.isEmpty
        VStack(alignment: .leading, spacing: 0) {
        ActivitySwipeRow(
            isRead: cluster.isRead,
            onMarkRead: { onMarkRead(cluster.events) },
            onDelete: { hasActor ? onMute(cluster) : onDelete(cluster.events) },
            deleteTitle: hasActor ? "Mute" : "Remove",
            deleteSymbol: hasActor ? "speaker.slash.fill" : "trash.fill"
        ) {
            Button {
                if cluster.expandsInline { toggle(cluster); return }
                open(lead, cluster: cluster)
            } label: {
                ActivityClusterCard(
                    cluster: cluster,
                    // Follow requests are actionable wherever they appear (All or Requests).
                    showRequestActions: lead.kind == .followRequest || (mode == .requests && lead.kind.isRequest),
                    busy: busy, expanded: isOpen,
                    onAccept: { onAccept(lead) }, onDecline: { onDecline(lead) },
                    onViewPost: { open(lead, cluster: cluster) }
                )
                .equatable()
                .modulaHeroSource("activity", key: lead.id)
            }
            .buttonStyle(ModulaPressStyle(scale: 0.985, haptic: nil))
            .disabled(busy).opacity(busy ? 0.6 : 1)
            .accessibilityHint(cluster.expandsInline ? (isOpen ? "Collapses the list" : "Shows all \(cluster.actors.count) people") : "")
        }
        .contextMenu { contextMenu(cluster) }
        .accessibilityRotorEntry(id: cluster.id, in: rotorNamespace)
        // Sibling of the row Button, never nested in it: the row still opens
        // the lead event exactly as before, and this visible 44pt control is
        // the only route the second layer needs (no pull, no hidden gesture —
        // vertical is scroll and horizontal is the swipe row).
        if cluster.offersSecondLayer {
            Button { toggle(cluster) } label: {
                // A compact text button with a chevron, not a full glass
                // pill: the disclosure is a footnote to the row above it
                // (Andrei, 2026-12-17).
                HStack(spacing: 4) {
                    Text(isOpen ? "Hide updates" : "Show \(cluster.events.count) updates")
                        .font(.footnote.weight(.semibold))
                    Image(systemName: "chevron.down")
                        .font(.caption2.weight(.bold))
                        .rotationEffect(.degrees(isOpen ? 180 : 0))
                }
                .foregroundStyle(.secondary)
                .frame(minHeight: ActivityLayoutMetrics.expanderMinHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(ModulaPressStyle(scale: 0.97, haptic: nil))
            .padding(.leading, ActivityLayoutMetrics.rowTextIndent)
            .padding(.bottom, 2)
            .accessibilityLabel(isOpen ? "Hide updates" : "Show \(cluster.events.count) updates")
            .accessibilityValue(isOpen ? "Expanded" : "Collapsed")
            .accessibilityIdentifier("activity.cluster-toggle.\(cluster.id)")
            if isOpen { secondLayer(cluster) }
        }
        // Hairline rhythm (Andrei, 2026-12-18: rows were bare text
        // floating on black): one quiet rule under every row, inset to
        // the text column, expanded layers included.
        Divider()
            .padding(.leading, ActivityLayoutMetrics.rowTextIndent)
            .padding(.top, 2)
            .opacity(0.55)
        }
    }

    /// The loaded events behind a stack, in place: who, when, and the comment
    /// preview where the server sent one. Person and event are separate real
    /// buttons; nothing here is fetched, invented, or gesture-only.
    private func secondLayer(_ cluster: ActivityCluster) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(cluster.secondLayerEvents.enumerated()), id: \.element.id) { index, event in
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 10) {
                        if let a = event.primaryActors.first {
                            Button { app.navigation.push(.profile(a.routeID, .overview)) } label: {
                                HStack(spacing: 10) {
                                    ModulaAvatar(initials: a.initials, url: a.avatarURL, size: 36, name: a.displayName)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(a.displayName).font(.subheadline.weight(.semibold)).lineLimit(1)
                                        Text(ActivityRelativeTime.string(from: event.createdAt))
                                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("View \(a.displayName)")
                        } else {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(event.descriptionText).font(.subheadline).lineLimit(2)
                                Text(ActivityRelativeTime.string(from: event.createdAt))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        Spacer(minLength: 8)
                        if event.destination.route != nil {
                            Button { open(event, cluster: cluster) } label: {
                                HStack(spacing: 3) {
                                    Text("Open").font(.footnote.weight(.semibold))
                                    Image(systemName: "chevron.right").font(.caption2.weight(.bold))
                                }
                                .padding(.horizontal, 10)
                                .frame(minHeight: GeneratedDesignContract.Layout.minimumTouchTarget)
                                .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Open update from \(event.primaryActors.first?.displayName ?? "this notification")")
                            .accessibilityIdentifier("activity.cluster-event.\(event.id)")
                        }
                    }
                    if let text = event.preview?.text, !text.isEmpty {
                        Text(text).font(.footnote).foregroundStyle(.secondary)
                            .lineLimit(3)
                            .padding(.leading, event.primaryActors.isEmpty ? 0 : 46)
                    }
                }
                .padding(.vertical, 7)
                .transition(calm ? .opacity : .offset(y: -CGFloat(index + 1) * 12).combined(with: .opacity))
            }
            if cluster.secondLayerHiddenCount > 0 {
                Text("+\(cluster.secondLayerHiddenCount) more")
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    .padding(.vertical, 7)
            }
        }
        .padding(.leading, ActivityLayoutMetrics.rowTextIndent)
        .padding(.bottom, 6)
    }

    @ViewBuilder private func contextMenu(_ cluster: ActivityCluster) -> some View {
        if !cluster.isRead { Button("Mark as Read", systemImage: "checkmark.circle") { onMarkRead(cluster.events) } }
        // Round 34: copy a mention / comment preview.
        if let text = cluster.lead.preview?.text, !text.isEmpty,
           cluster.lead.subject?.kind != .comment {
            Button("Copy Text", systemImage: "doc.on.doc") {
                // A post preview inherits its post's audience.
                if let subject = cluster.lead.subject, subject.kind == .post {
                    PostSharing.ifPublic(postID: subject.id, app: app) { _ in
                        UIPasteboard.general.string = text
                        HapticEngine.shared.play(.confirmation)
                    }
                } else {
                    UIPasteboard.general.string = text
                    HapticEngine.shared.play(.confirmation)
                }
            }
        }
        if let a = cluster.actors.first {
            Button("View \(a.displayName)", systemImage: "person.crop.circle") { app.navigation.push(.profile(a.routeID, .overview)) }
            Button("Mute \(a.displayName)", systemImage: "speaker.slash") { onMute(cluster) }
        }
        // Corrections stay single-row: a stack shows its lead explanation
        // above, but one rule should not be derived from a grouped row.
        // Never an announcement mirror either: its push is sent
        // separately, so a priority rule on the mirror would do nothing.
        if cluster.lead.priority != nil, !cluster.isStack, !cluster.lead.isAnnouncement {
            Divider()
            Button("Snooze Like This for a Day", systemImage: "moon.zzz") { correct(cluster.lead, action: "snooze") }
            Button("Less Like This", systemImage: "tray.full") { correct(cluster.lead, action: "less_like_this") }
            Button("Always Interrupt", systemImage: "bell.badge") { correct(cluster.lead, action: "always_interrupt") }
        }
        if cluster.lead.kind != .followRequest {
            Button("Snooze for a Day", systemImage: "moon.zzz") {
                Task { await app.activity.snooze(cluster.events, mode: mode) }
            }
        }
        Button("Remove Notification", systemImage: "trash", role: .destructive) { onDelete(cluster.events) }
        Divider()
        Button("Notification Settings", systemImage: "bell.badge") { app.navigation.open(.settings(.notifications(.root))) }
    }

    /// Inline correction (find 30): the server derives the scope from the
    /// recorded row and answers with the saved rule; future notifications
    /// change, this row keeps the reason it arrived with. Always interrupt
    /// still obeys Focus, quiet hours and iOS settings.
    private func correct(_ event: ActivityEvent, action: String) {
        Task {
            do {
                var body: [String: JSONValue] = ["action": .string(action)]
                if action == "snooze" { body["snoozeHours"] = .number(24) }
                let value = try await app.client.authenticatedJSON(
                    "POST",
                    path: "/v1/notifications/\(event.id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? event.id)/priority-correction",
                    body: .object(body)
                )
                let label = value["rule"]?["scopeLabel"]?.string ?? "notifications like this"
                HapticEngine.shared.play(.success)
                app.navigation.flash("Saved for \(label). Manage it in Notification Settings.", symbol: "bell.badge")
            } catch APIError.routeNotFound {
                app.navigation.flash("Notification rules are not on this server yet.", symbol: "exclamationmark.triangle")
            } catch {
                HapticEngine.shared.play(.failure)
                app.navigation.flash((error as? APIError)?.userFacingMessage ?? "Couldn't save that rule", symbol: "exclamationmark.triangle")
            }
        }
    }

    private func open(_ event: ActivityEvent, cluster: ActivityCluster) {
        if let route = event.destination.route {
            ModulaHeroMorph.arm(ModulaHeroMorph.sourceID(scope: heroScope, kind: "activity", key: event.id), for: route)
        }
        onMarkRead(cluster.events); onOpen(event)
    }

    private func toggle(_ cluster: ActivityCluster) {
        HapticEngine.shared.play(expanded.contains(cluster.id) ? .selection : .contextOpen)
        withAnimation(calm ? .easeOut(duration: 0.15) : .spring(response: 0.42, dampingFraction: 0.82)) {
            if expanded.contains(cluster.id) { expanded.remove(cluster.id) }
            else { expanded.insert(cluster.id); onMarkRead(cluster.events) }
        }
    }

    /// Grouped follows open inline into each person with their own Follow back.
    private func expandedFollowers(_ cluster: ActivityCluster) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(cluster.events.prefix(20).enumerated()), id: \.element.id) { index, event in
                if let a = event.primaryActors.first {
                    HStack(spacing: 12) {
                        Button { app.navigation.push(.profile(a.routeID, .overview)) } label: {
                            HStack(spacing: 10) {
                                ModulaAvatar(initials: a.initials, url: a.avatarURL, size: 36, name: a.displayName)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(a.displayName).font(.subheadline.weight(.semibold)).lineLimit(1)
                                    Text([a.handle.map { "@\($0)" }, ActivityRelativeTime.string(from: event.createdAt)].compactMap { $0 }.joined(separator: " · "))
                                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                        }.buttonStyle(.plain)
                        Spacer(minLength: 8)
                        ActivityFollowBackButton(actor: a, compact: true)
                    }
                    .padding(.vertical, 7)
                    .transition(calm ? .opacity : .offset(y: -CGFloat(index + 1) * 12).combined(with: .opacity))
                }
            }
        }
        .padding(.leading, ActivityLayoutMetrics.rowTextIndent)
        .padding(.bottom, 6)
    }

    /// Round 34 speed: memoised (see ActivitySectionsCache).
    private var sections: [(section: ActivityTimelineSection, clusters: [ActivityCluster])] {
        let source = feedEvents
        return ActivitySectionsCache.sections(events: source, newIDs: newIDs) { buildSections(source) }
    }

    private func buildSections(_ events: [ActivityEvent]) -> [(section: ActivityTimelineSection, clusters: [ActivityCluster])] {
        var buckets: [ActivityTimelineSection: [ActivityEvent]] = [:]
        for e in events {
            let sec: ActivityTimelineSection
            if newIDs.contains(e.id) || (newIDs.isEmpty && !e.isRead) { sec = .new }
            else if e.groupHint?.lowercased() == "today" { sec = .today }
            else { sec = ActivityTimelineSection.section(for: e.createdAt) }
            buckets[sec, default: []].append(e)
        }
        return ActivityTimelineSection.allCases.compactMap { sec in
            guard let ev = buckets[sec], !ev.isEmpty else { return nil }
            return (sec, ActivityCluster.build(ev))
        }
    }
}

/// Empty state with real suggestions from `GET /v1/discover` (suggestedProfiles).
struct ActivitySuggestedPeople: View {
    @Environment(AppEnvironment.self) private var app
    @State private var people: [DiscoverPerson] = []
    @State private var followed: Set<String> = []

    /// Seed/test accounts from staging never belong in suggestions.
    static func isFixture(_ person: DiscoverPerson) -> Bool {
        ModulaFixtureFilter.isFixture(name: person.displayName, handle: person.handle)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !people.isEmpty {
                Text("Suggested for you").font(.headline).padding(.top, 18).padding(.bottom, 4)
                ForEach(people.prefix(6)) { person in
                    HStack(spacing: 12) {
                        Button { app.navigation.push(.profile(person.routeID, .overview)) } label: {
                            HStack(spacing: 12) {
                                ModulaAvatar(initials: String(person.displayName.prefix(2)).uppercased(), url: person.avatarURL, size: 44, name: person.displayName)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(person.displayName).font(.subheadline.weight(.semibold)).lineLimit(1)
                                    Text(person.followsViewer ? "@\(person.handle) · Follows you" : "@\(person.handle)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                            }
                        }.buttonStyle(.plain)
                        Spacer(minLength: 6)
                        let done = followed.contains(person.id) || person.isFollowing
                        Button {
                            guard !done else { return }
                            Task {
                                if await app.profile.follow(profileID: person.id, handle: person.handle) {
                                    followed.insert(person.id); HapticEngine.shared.play(.success)
                                }
                            }
                        } label: {
                            Text(done ? "Following" : (person.followsViewer ? "Follow back" : "Follow"))
                                .font(.footnote.weight(.semibold))
                                .padding(.horizontal, GeneratedDesignContract.Spacing.md)
                                .frame(minHeight: GeneratedDesignContract.Layout.minimumTouchTarget)
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .modulaPrimaryCTA()
                        .disabled(done)
                    }
                    .padding(.vertical, 6)
                }
            }
        }
        .task {
            guard ModulaPreferences.showsSuggestedPeople else { return }
            people = ((try? await GreenfieldDiscoverRepository(client: app.client).people(cursor: nil).items) ?? [])
                .filter { !Self.isFixture($0) }
        }
    }
}


/// Seed/test accounts from staging never belong in suggestions or Catch up.
enum ModulaFixtureFilter {
    static func isFixture(name: String, handle: String) -> Bool {
        let name = name.lowercased()
        let handle = handle.lowercased()
        let markers = ["fixture", "alpha", "test", "block ", "phase ", "qa_", "demo_", "searchable", "seed", "dummy", "sample"]
        if markers.contains(where: { name.contains($0) || handle.contains($0.trimmingCharacters(in: .whitespaces)) }) { return true }
        // Generated seed accounts end in a hex suffix ("Searchable Founder 3fa9c2", "user_9b1e4d7a").
        let hexSuffix = #"[\s_\-][0-9a-f]{5,}$"#
        return name.range(of: hexSuffix, options: .regularExpression) != nil
            || handle.range(of: hexSuffix, options: .regularExpression) != nil
            || handle.hasPrefix("vps-") || handle.contains("-checked-")
            || looksGenerated(handle)
    }

    /// Machine-made handles such as "b14bmsb2xub7n73r", "p6smrq8pwcc" or "macb17863988517690": letters and
    /// digits only, 8+ long, and either 2+ digits with 3+ letter/digit switches or 40%+ digits (6+). Real handles ("andrei.modula", "sam2024") don't qualify.
    static func looksGenerated(_ handle: String) -> Bool {
        let h = handle.lowercased()
        guard h.count >= 8, h.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }) else { return false }
        let digits = h.filter(\.isNumber).count
        // Long digit runs ("macb17863988517690"): mostly numbers.
        if digits >= 6 && digits * 5 >= h.count * 2 { return true }
        guard digits >= 2 else { return false }
        var switches = 0
        var last: Bool?
        for c in h {
            let isDigit = c.isNumber
            if let last, last != isDigit { switches += 1 }
            last = isDigit
        }
        return switches >= 3
    }
}


extension ActivityTimelineSection {
    var glassSymbol: String {
        switch self {
        case .new: "sparkles"
        case .today: "sun.max.fill"
        case .yesterday: "calendar"
        case .earlier: "clock.arrow.circlepath"
        }
    }
}


/// "Last 24 hours" glance strip above the timeline: likes, comments, follows and reposts counted from the
/// notifications already loaded (no extra request). Hidden when nothing happened in the last day.
struct ActivityDaySummary: View {
    let events: [ActivityEvent]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private struct Stat: Identifiable { let id: String; let symbol: String; let count: Int; let noun: String }

    private var stats: [Stat] {
        let cutoff = Date().addingTimeInterval(-86_400)
        var likes = 0, comments = 0, follows = 0, reposts = 0
        for e in events where e.createdAt >= cutoff {
            let n = max(1, e.primaryActors.count)
            switch e.kind {
            case .like, .reaction: likes += n
            case .comment, .mention: comments += 1
            case .follow, .followRequest, .followAccepted: follows += n
            case .repost, .share: reposts += n
            default: break
            }
        }
        return [
            Stat(id: "likes", symbol: "heart.fill", count: likes, noun: likes == 1 ? "like" : "likes"),
            Stat(id: "comments", symbol: "bubble.left.fill", count: comments, noun: comments == 1 ? "comment" : "comments"),
            Stat(id: "follows", symbol: "person.fill.badge.plus", count: follows, noun: follows == 1 ? "follow" : "follows"),
            Stat(id: "reposts", symbol: "arrow.2.squarepath", count: reposts, noun: reposts == 1 ? "repost" : "reposts"),
        ].filter { $0.count > 0 }
    }

    var body: some View {
        let items = stats
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("Last 24 hours").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, s in
                        HStack(spacing: 5) {
                            Image(systemName: s.symbol).font(.caption.weight(.bold))
                            Text("\(s.count)").font(.subheadline.weight(.bold)).monospacedDigit()
                                .contentTransition(.numericText(value: Double(s.count)))
                        }
                        .padding(.horizontal, 12).frame(height: 34)
                        .modulaGlass(in: Capsule(), interactive: false)
                        .modulaAppear(delay: reduceMotion ? 0 : Double(index) * 0.05)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(s.count) \(s.noun)")
                    }
                    Spacer(minLength: 0)
                }
                .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: items.map(\.count))
            }
            .padding(.vertical, 8)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Last 24 hours")
            .accessibilityIdentifier("activity.daySummary")
        }
    }
}

// Round 11 speed: Activity rows skip re-rendering unless their own data changes. Callbacks are
// excluded on purpose — they only capture the row's lead event, which `cluster` already covers.
extension ActivityClusterCard: Equatable {
    nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.cluster == rhs.cluster && lhs.showRequestActions == rhs.showRequestActions
            && lhs.busy == rhs.busy && lhs.expanded == rhs.expanded
    }
}
