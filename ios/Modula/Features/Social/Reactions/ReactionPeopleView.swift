import SwiftUI

/// Reactions counts: total, the viewer's reaction and a per-kind
/// breakdown, as a compact panel that hugs its content. Andrei,
/// 2026-12-15: the full page was mostly empty for one reaction, so
/// every in-app door (detail chip, feed cluster, post menu) presents
/// this as a panel; the pushed form remains only for the
/// `/post/:id/reactions` deep link. Data: GET /v1/posts/:id/reactions
/// (`viewerReaction`, `total`, `byType`). The server does not return
/// who reacted, so no people are listed (no fabricated names), and
/// the old filter buttons to nowhere are gone: rows are information.
/// When the post itself is cached the panel can really change or
/// remove your reaction, through the same writer as the card.
struct ReactionPeopleView: View {
    let postID: String
    var summary: ReactionSummary?
    /// True inside the central sheet: own title and close, no greedy
    /// scroll view for the sheet to mis-measure (accessibility sizes
    /// still scroll inside, so nothing clips).
    var isPanel = false
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var loaded: ReactionSummary?
    @State private var loading = false
    @State private var failed = false
    @State private var barsIn = false

    private var calm: Bool { ModulaEffectGate.reduceMotion(systemReduceMotion) }
    private var cachedPost: SocialPost? { app.postActions.cachedPost(id: postID) }
    /// Shared engagement first, so the panel's own buttons never leave
    /// it showing a stale local copy.
    private var current: ReactionSummary? {
        cachedPost?.engagement.reactionSummary ?? loaded ?? summary
    }

    var body: some View {
        Group {
            if isPanel && !typeSize.isAccessibilitySize {
                content
            } else if isPanel {
                ScrollView { content }
            } else {
                ScrollView { content }
                    .modulaRefreshable { await load() }
                    .modulaSoftScrollEdge()
                    .navigationTitle("Reactions")
            }
        }
        .task { if loaded == nil { await load() } }
        .onAppear {
            // Bars grow in once (skipped when motion is reduced, the
            // system setting or modula's own extra reduction).
            if calm { barsIn = true } else {
                withAnimation(.spring(response: 0.45, dampingFraction: 0.85).delay(0.05)) { barsIn = true }
            }
        }
        .accessibilityIdentifier("post.people.reactions")
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 16) {
            if isPanel {
                HStack(spacing: ModulaSpacing.sm) {
                    Text("Reactions")
                        .font(.headline)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    ModulaCloseButton(style: .inline)
                }
            }
            if let current, current.total > 0 {
                header(current)
                breakdown(current)
            } else if loading && current == nil {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 96)
                    .accessibilityLabel("Loading reactions")
            } else if failed && current == nil {
                VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                    Label("Couldn't load reactions", systemImage: "face.smiling")
                        .font(.subheadline.weight(.semibold))
                    Button("Try again") { Task { await load() } }
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: 44)
                }
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    Text("No reactions yet").font(.subheadline.weight(.semibold))
                    Text("Reactions on this post show up here.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .frame(minHeight: 64, alignment: .leading)
            }
            if let cachedPost {
                controls(cachedPost)
            }
            if !ReactionBackendCapabilities.reactionsListHTTP, (current?.total ?? 0) > 0 {
                Label("Counts only. modula doesn't share who reacted.", systemImage: "lock")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(ModulaSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(calm ? nil : .spring(response: 0.35, dampingFraction: 0.85), value: current)
    }

    private func load() async {
        loading = true
        defer { loading = false }
        if let fresh = await app.postActions.refreshReactionSummary(postID: postID) {
            withAnimation(calm ? nil : .snappy) { loaded = fresh }
            failed = false
        } else if current == nil {
            failed = true
        }
    }

    /// Change or remove your own reaction for real, or not at all:
    /// only when the post is cached (a deep link with no post keeps
    /// counts alone, never dead controls). The server has no sad or
    /// angry kind, so those glyphs stay your local glyph on a Like,
    /// exactly as on the card.
    @ViewBuilder
    private func controls(_ post: SocialPost) -> some View {
        let reacted = post.liked || post.viewerReaction != nil
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            ModulaReactionPicker(
                options: PostEmojiReaction.quick.map {
                    ModulaEmojiReactionOption(id: $0.emoji, emoji: $0.emoji, title: $0.title)
                },
                selectedID: reacted
                    ? (PostEmojiReactionStore.shared.emoji(for: post.id)
                        ?? post.viewerReaction?.emoji ?? PostEmojiReaction.heart.emoji)
                    : nil,
                onPick: { _ = PostReactionWriter.write(app: app, post: post, option: .custom($0.emoji)) },
                paused: app.actingActor.isActingAsNonPrimary
            )
            .accessibilityIdentifier("post.reactions.panel.picker")
            if reacted {
                Button(role: .destructive) {
                    _ = PostReactionWriter.write(app: app, post: post, option: nil)
                } label: {
                    Label("Remove reaction", systemImage: "xmark.circle")
                        .font(.subheadline.weight(.semibold))
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("post.reactions.panel.remove")
            }
        }
    }

    private func header(_ summary: ReactionSummary) -> some View {
        HStack(alignment: .center, spacing: ModulaSpacing.sm) {
            HStack(spacing: -6) {
                ForEach(summary.rankedKinds.prefix(3), id: \.self) { kind in
                    Text(kind.emoji)
                        .font(.title3)
                        .padding(ModulaSpacing.xxs)
                        .background(Circle().fill(Color.primary.opacity(0.06)))
                }
            }
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                Text(summary.total, format: .number)
                    .font(.title.weight(.bold).monospacedDigit())
                    .contentTransition(.numericText(value: Double(summary.total)))
                Text(summary.total == 1 ? "reaction" : "reactions")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Spacer()
            if let mine = summary.viewerReaction {
                Label("You · \(mine.emoji)", systemImage: "checkmark.circle.fill")
                    .font(.footnote.weight(.semibold))
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .modulaGlass(in: Capsule(), interactive: false)
                    .accessibilityLabel("You reacted \(mine.accessibilityName)")
            }
        }
    }

    private func breakdown(_ summary: ReactionSummary) -> some View {
        let kinds = summary.rankedKinds
        let top = max(kinds.first.map { summary.count(for: $0) } ?? 1, 1)
        return VStack(spacing: 4) {
            ForEach(kinds, id: \.self) { kind in
                ReactionCountRow(
                    kind: kind,
                    count: summary.count(for: kind),
                    total: summary.total,
                    top: top,
                    barsIn: barsIn,
                    tint: app.appearance.liveAccent)
            }
        }
    }
}

/// One counts row: emoji in a soft disc, name, count and a readable
/// share, over a slim accent bar. A single reaction reads as a
/// finished small panel, not a heavy black chart of one.
private struct ReactionCountRow: View {
    let kind: SocialReaction
    let count: Int
    let total: Int
    let top: Int
    let barsIn: Bool
    let tint: Color

    var body: some View {
        HStack(spacing: ModulaSpacing.sm) {
            Text(kind.emoji)
                .font(.title3)
                .frame(width: 38, height: 38)
                .background(Circle().fill(Color.primary.opacity(0.06)))
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: ModulaSpacing.sm) {
                    Text(kind.accessibilityName).font(.subheadline.weight(.semibold))
                    Spacer()
                    Text(count, format: .number)
                        .font(.subheadline.monospacedDigit())
                        .contentTransition(.numericText(value: Double(count)))
                    Text(percent)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 42, alignment: .trailing)
                }
                GeometryReader { geo in
                    Capsule().fill(Color.primary.opacity(0.08))
                        .overlay(alignment: .leading) {
                            Capsule()
                                .fill(tint.opacity(0.6))
                                .frame(width: barsIn ? geo.size.width * CGFloat(count) / CGFloat(top) : 0)
                        }
                }
                .frame(height: 4)
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(kind.accessibilityName), \(count) of \(total), \(percent.replacingOccurrences(of: "%", with: " percent"))")
    }

    private var percent: String {
        guard total > 0 else { return "" }
        return "\(Int((Double(count) / Double(total) * 100).rounded()))%"
    }
}
