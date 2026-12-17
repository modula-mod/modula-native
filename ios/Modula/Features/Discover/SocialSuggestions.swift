import SwiftUI

// MARK: - Round 11: follow suggestions + trending tags (Community home, reusable)

/// Hashtags counted across posts already loaded on this device. Honest fallback for "Trending
/// tags" when the server sends no trending topics: counts are real, and labelled as such.
enum TrendingTagCounter {
    // Compiled once; same token rules as post text links (#letters/digits/underscore, 1…64).
    nonisolated(unsafe) private static let regex = try? NSRegularExpression(pattern: #"(?<![\p{L}\p{N}_/&])#([\p{L}\p{N}_]{1,64})"#)

    struct Tag: Identifiable, Hashable, Sendable {
        let label: String
        let count: Int
        var id: String { label.lowercased() }
    }

    /// Most-used tags first (ties: alphabetical); one count per post; pure digits skipped.
    static func top(from texts: [String], limit: Int = 12, minimumPosts: Int = 2) -> [Tag] {
        guard let regex else { return [] }
        var counts: [String: (label: String, count: Int)] = [:]
        for raw in texts {
            // Find 253a B1: a hidden tag must not surface as a trending tag.
            let text = ModulaRichText.redactingHiddenContent(in: raw)
            var seenInPost = Set<String>()
            let range = NSRange(text.startIndex..., in: text)
            for match in regex.matches(in: text, range: range) {
                guard let r = Range(match.range(at: 1), in: text) else { continue }
                let label = String(text[r])
                guard label.contains(where: { !$0.isNumber }) else { continue }
                let key = label.lowercased()
                guard seenInPost.insert(key).inserted else { continue }
                counts[key, default: (label, 0)].count += 1
            }
        }
        return counts.values
            .filter { $0.count >= minimumPosts }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.label.localizedCaseInsensitiveCompare($1.label) == .orderedAscending }
            .prefix(limit)
            .map { Tag(label: $0.label, count: $0.count) }
    }
}

/// People to follow, from Discover's suggested profiles. Hidden when Settings › Personalisation ›
/// Suggested people is off, when signed out, or when there is nobody left to suggest -- and it
/// never loads people in the first two states, wherever it is mounted.
struct ModulaFollowSuggestionsRail: View {
    var title: String = "People to follow"
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("social.suggestions.dismissed") private var dismissedRaw = ""

    private var dismissed: Set<String> { Set(dismissedRaw.split(separator: ",").map(String.init)) }

    private var people: [DiscoverPerson] {
        let own = app.auth.account?.primaryHandle.lowercased()
        return app.discover.people.items
            .filter { !$0.isFollowing && !dismissed.contains($0.id) && $0.handle.lowercased() != own }
            .prefix(12)
            .map { $0 }
    }

    var body: some View {
        Group {
            if ModulaPreferences.showsSuggestedPeople, app.auth.isSignedIn, !people.isEmpty {
                VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                    ModulaSectionHeader(title: title)
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: ModulaSpacing.sm) {
                            ForEach(people) { person in
                                FollowSuggestionCard(person: person, busy: app.discover.followBusyID == person.id) {
                                    Task { _ = await app.discover.follow(person, signedIn: app.auth.isSignedIn) }
                                } onDismiss: {
                                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { dismiss(person) }
                                } onOpen: {
                                    app.navigation.push(.profile(person.handle, .overview))
                                }
                                .equatable()
                                .transition(.opacity.combined(with: .scale(scale: 0.9)))
                            }
                        }
                        .scrollTargetLayout()
                    }
                    .scrollTargetBehavior(.viewAligned)
                    .scrollClipDisabled()
                }
                .accessibilityIdentifier("social.suggestions")
            }
        }
        .task {
            guard ModulaPreferences.showsSuggestedPeople, app.auth.isSignedIn else { return }
            await app.discover.loadIfNeeded(.people)
        }
    }

    private func dismiss(_ person: DiscoverPerson) {
        var ids = Array(dismissed)
        ids.append(person.id)
        dismissedRaw = ids.suffix(200).joined(separator: ",")
        HapticEngine.shared.play(.selection)
    }
}

private struct FollowSuggestionCard: View, Equatable {
    let person: DiscoverPerson
    let busy: Bool
    var onFollow: () -> Void
    var onDismiss: () -> Void
    var onOpen: () -> Void

    nonisolated static func == (lhs: Self, rhs: Self) -> Bool { lhs.person == rhs.person && lhs.busy == rhs.busy }

    var body: some View {
        VStack(spacing: ModulaSpacing.xs) {
            Button(action: onOpen) {
                VStack(spacing: ModulaSpacing.xxs) {
                    ModulaAvatar(initials: person.initials, url: person.avatarURL, size: 60, name: person.displayName)
                    Text(person.displayName)
                        .font(.subheadline.weight(.semibold))
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .minimumScaleFactor(0.8)
                    Text("@\(person.handle)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)
                    if person.followsViewer {
                        Text("Follows you").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens their identity")
            Spacer(minLength: 0)
            Button(person.followsViewer ? "Follow back" : "Follow", action: onFollow)
                .buttonStyle(.modulaPrimaryWide)
                .disabled(busy)
                .accessibilityIdentifier("social.suggestions.follow.\(person.id)")
        }
        .padding(ModulaSpacing.sm)
        .frame(width: 156)
        .frame(minHeight: 196)
        .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous), interactive: false)
        .overlay(alignment: .topTrailing) {
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                    .frame(width: ModulaLayout.minimumTouch, height: ModulaLayout.minimumTouch)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Not interested in \(person.displayName)")
        }
    }
}

/// Trending tags as glass chips. Server trending topics first; otherwise tags counted across
/// posts already on this device (labelled "From posts you've seen"). Tap searches the tag.
struct ModulaTrendingTagsRow: View {
    @Environment(AppEnvironment.self) private var app

    private var serverTopics: [DiscoverTopic] { Array(app.discover.topics.items.prefix(12)) }

    /// Speed: counted once per change of the shared post store, not on every render.
    @State private var localTags: [TrendingTagCounter.Tag] = []

    var body: some View {
        let topics = serverTopics
        let tags = topics.isEmpty ? localTags : []
        Group {
            if !topics.isEmpty || !tags.isEmpty {
                VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                    ModulaSectionHeader(title: "Trending tags", subtitle: topics.isEmpty ? "From posts you've seen" : nil)
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: ModulaSpacing.xs) {
                            if !topics.isEmpty {
                                ForEach(topics) { topic in
                                    chip(label: topic.label, detail: topic.postCountLabel, query: topic.query)
                                }
                            } else {
                                ForEach(tags) { tag in
                                    chip(label: tag.label, detail: tag.count == 1 ? "1 post" : "\(tag.count) posts", query: "#\(tag.label)")
                                }
                            }
                        }
                    }
                    .scrollClipDisabled()
                }
                .accessibilityIdentifier("social.trending-tags")
            }
        }
        .task { await app.discover.loadIfNeeded(.topics) }
        .task(id: app.posts.revision) {
            guard serverTopics.isEmpty else { return }
            localTags = TrendingTagCounter.top(from: app.posts.posts.values.compactMap(\.text))
        }
    }

    private func chip(label: String, detail: String?, query: String) -> some View {
        Button {
            HapticEngine.shared.play(.navigation)
            app.navigation.push(.search(.root(query)))
        } label: {
            HStack(spacing: ModulaSpacing.xxs) {
                Text(label.hasPrefix("#") ? label : "#\(label)").font(.subheadline.weight(.semibold))
                if let detail {
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, ModulaSpacing.sm)
            .frame(minHeight: ModulaLayout.minimumTouch)
            .contentShape(Capsule())
        }
        .buttonStyle(ModulaPressStyle())
        .modulaGlass(in: Capsule(), interactive: true)
        .accessibilityLabel("\(label), \(detail ?? "")")
    }
}
