import SwiftUI

// MARK: - Round 11: poll + quote cards on feed posts

/// Poll and quoted post under a post's text. Renders nothing for posts without either.
struct PostExtras: View {
    let post: SocialPost

    var body: some View {
        if post.poll != nil || post.quoted != nil || post.communityNote?.isShown == true {
            VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                // P15: the shown community note sits above the poll / quote.
                if let note = post.communityNote, note.isShown { CommunityNoteCard(post: post, note: note) }
                if let poll = post.poll { PostPollCard(post: post, poll: poll) }
                if let quoted = post.quoted { PostQuoteCard(quoted: quoted) }
            }
        }
    }
}

struct PostPollCard: View {
    let post: SocialPost
    @State private var poll: SocialPostPoll
    @State private var voting = false
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(post: SocialPost, poll: SocialPostPoll) {
        self.post = post
        self._poll = State(initialValue: poll)
    }

    private var canVote: Bool { app.postActions.capabilities.pollVote && !poll.isClosed() && app.auth.isSignedIn }
    /// Results show once you voted, the poll closed, or voting isn't available on this server.
    private var showsResults: Bool { poll.hasVoted || poll.isClosed() || !canVote }

    var body: some View {
        let percents = poll.percentages()
        let leaders = poll.leaders
        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
            // When the composer used the question as the post text (empty body), the
            // question is already showing above — don't print it twice.
            if let question = poll.question, question.trimmingCharacters(in: .whitespacesAndNewlines) != post.text?.trimmingCharacters(in: .whitespacesAndNewlines) {
                Text(question)
                    .font(.subheadline.weight(.semibold))
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(poll.options) { option in
                optionRow(option, percent: percents[option.id] ?? 0, leading: leaders.contains(option.id))
            }
            Text(footer)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(ModulaSpacing.sm)
        .modulaPostInnerSurface(in: RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous))
        .onChange(of: post.poll) { _, fresh in if let fresh, !voting { poll = fresh } }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("post.poll.\(post.id)")
    }

    @ViewBuilder
    private func optionRow(_ option: SocialPostPoll.Option, percent: Int, leading: Bool) -> some View {
        let mine = poll.viewerVotes.contains(option.id)
        let row = HStack(spacing: ModulaSpacing.xs) {
            if mine { Image(systemName: "checkmark.circle.fill").accessibilityHidden(true) }
            // Find 405: the choice's own image, fixed size so options
            // with and without one keep one rhythm and results never
            // jump. Decorative to VoiceOver only in the sense that the
            // row label below carries the real alt text.
            if let imageURL = option.imageURL {
                ModulaRemoteImage(url: imageURL, cacheKey: "poll-option:\(poll.id):\(option.id)", maximumPixelSize: 192) { phase in
                    switch phase {
                    case .success(let image): Image(uiImage: image).resizable().scaledToFill()
                    default: Color.primary.opacity(0.08)
                    }
                }
                .frame(width: 48, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: ModulaRadius.control, style: .continuous))
                .accessibilityHidden(true)
            }
            Text(option.text)
                .font(.subheadline.weight(leading && showsResults ? .semibold : .regular))
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: ModulaSpacing.xs)
            if showsResults {
                Text("\(percent)%")
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .contentTransition(.numericText())
            }
        }
        .padding(.horizontal, ModulaSpacing.sm)
        .frame(minHeight: ModulaLayout.minimumTouch)
        .background(alignment: .leading) {
            if showsResults {
                // Round 12 speed: a shape that fills its fraction, not a GeometryReader per option row.
                ModulaFractionFill(fraction: Double(percent) / 100, cornerRadius: ModulaRadius.control)
                    .fill(Color.primary.opacity(leading ? 0.16 : 0.08))
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: ModulaRadius.control, style: .continuous)
                .strokeBorder(Color.primary.opacity(showsResults ? 0 : 0.22), lineWidth: 1)
        }
        .clipShape(RoundedRectangle(cornerRadius: ModulaRadius.control, style: .continuous))

        if canVote && !poll.hasVoted {
            Button { vote(option) } label: { row.contentShape(Rectangle()) }
                .buttonStyle(ModulaPressStyle())
                .disabled(voting)
                .accessibilityLabel("Vote \(option.text)\(option.imageAltText.map { ". Image: \($0)" } ?? "")")
                .accessibilityHint(app.actingActor.engagementPauseHint(.pollVote) ?? "")
                .accessibilityIdentifier("post.poll.option.\(option.id)")
        } else {
            row
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(option.text), \(percent) percent\(mine ? ", your vote" : "")\(option.imageAltText.map { ". Image: \($0)" } ?? "")")
        }
    }

    private var footer: String {
        let total = poll.totalVotes
        var parts = [total == 1 ? "1 vote" : "\(total.formatted()) votes"]
        if poll.isClosed() {
            parts.append("Final results")
        } else if let closesAt = poll.closesAt {
            parts.append(Self.timeLeft(until: closesAt))
        }
        if !app.postActions.capabilities.pollVote && !poll.isClosed() && !poll.hasVoted {
            parts.append("Voting isn't available yet")
        }
        return parts.joined(separator: " · ")
    }

    nonisolated static func timeLeft(until date: Date, now: Date = Date()) -> String {
        let seconds = max(0, date.timeIntervalSince(now))
        if seconds < 3_600 { return "\(max(1, Int(seconds / 60))) min left" }
        if seconds < 86_400 { return "\(Int(seconds / 3_600)) h left" }
        let days = Int(seconds / 86_400)
        return days == 1 ? "1 day left" : "\(days) days left"
    }

    private func vote(_ option: SocialPostPoll.Option) {
        guard canVote, !voting else { return }
        // No optimistic tally for a vote that will pause: the controller
        // guards again, but this view applies its own vote first.
        if app.actingActor.isActingAsNonPrimary {
            app.actingActor.noteEngagementPaused(.pollVote)
            return
        }
        let before = poll
        voting = true
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.3)) { poll.applyVote(option.id) }
        HapticEngine.shared.play(.selection)
        Task {
            let fresh = await app.postActions.votePoll(post, optionID: option.id)
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.3)) {
                if let freshPoll = fresh?.poll { poll = freshPoll } else if fresh == nil { poll = before }
            }
            if fresh == nil {
                HapticEngine.shared.play(.failure)
                ModulaToastCenter.shared.show("Couldn't record your vote", symbol: "exclamationmark.triangle")
            }
            voting = false
        }
    }
}

/// The quoted original inside a post: author, text and first photo; tap opens it.
struct PostQuoteCard: View {
    let quoted: SocialQuotedPost
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        Button {
            guard !quoted.unavailable else { return }
            HapticEngine.shared.play(.navigation)
            app.navigation.push(.post(quoted.id, .root))
        } label: {
            HStack(alignment: .top, spacing: ModulaSpacing.sm) {
                VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
                    if quoted.unavailable {
                        Label("This post isn't available", systemImage: "eye.slash")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        if let author = quoted.author {
                            HStack(spacing: ModulaSpacing.xs) {
                                ModulaAvatar(initials: author.initials, url: author.avatarURL, size: 20, name: author.displayName)
                                Text(author.displayName).font(.subheadline.weight(.semibold))
                                    .fixedSize(horizontal: false, vertical: true)
                                if let date = quoted.createdAt {
                                    Text(ModulaTimeFormat.short(date)).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        if let text = quoted.text {
                            Text(ModulaRichText.attributed(text, revealSpoilers: false))
                                .font(.subheadline)
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                        } else if quoted.mediaCount > 0 {
                            Text(quoted.mediaCount == 1 ? "1 photo" : "\(quoted.mediaCount) photos")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !quoted.unavailable, let thumb = quoted.thumbnailURL {
                    ModulaRemoteImage(url: thumb, cacheKey: "quote:\(quoted.id)", maximumPixelSize: 240) { phase in
                        switch phase {
                        case .success(let image): Image(uiImage: image).resizable().scaledToFill()
                        default: Color.primary.opacity(0.08)
                        }
                    }
                    .frame(width: 64, height: 64)
                    .clipShape(RoundedRectangle(cornerRadius: ModulaRadius.control, style: .continuous))
                    .accessibilityHidden(true)
                }
            }
            .padding(ModulaSpacing.sm)
            .contentShape(Rectangle())
        }
        .buttonStyle(ModulaPressStyle())
        // A quote keeps a subtle hairline so it reads as someone else's post.
        .modulaPostInnerSurface(in: RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous), interactive: !quoted.unavailable)
        .accessibilityLabel(accessibilityText)
        .accessibilityHint(quoted.unavailable ? "" : "Opens the quoted post")
        .accessibilityIdentifier("post.quote.\(quoted.id)")
    }

    private var accessibilityText: String {
        if quoted.unavailable { return "Quoted post unavailable" }
        return "Quoting \(quoted.author?.displayName ?? "a post"): \(quoted.text.map(ModulaRichText.plainText) ?? "")"
    }
}

// MARK: - Find 210a: Quotes list

/// The real quotes of a post, newest first, from GET /v1/posts/:id/quotes.
/// No detach here (that needs server schema, parked). The server skips every
/// quote this viewer cannot read, so when the stored count is higher than
/// the fully loaded list the footer says so plainly instead of pretending
/// the list is the total. A server without the route says that, never an
/// empty list.
struct PostQuotesView: View {
    let postID: String
    @Environment(AppEnvironment.self) private var app
    @State private var items: [SocialPost] = []
    @State private var nextCursor: String?
    @State private var hasMore = false
    @State private var quoteCount = 0
    @State private var loading = true
    @State private var loadingMore = false
    @State private var failure: PostQuotesLogic.Failure?

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: ModulaSpacing.md) {
                if loading && items.isEmpty {
                    ProgressView().frame(maxWidth: .infinity).padding(.top, 60)
                } else if let failure, items.isEmpty {
                    failureView(failure)
                } else if items.isEmpty {
                    emptyView
                } else {
                    ForEach(items) { post in
                        SharedFeedPostCard(post: post, identifierPrefix: "quotes")
                    }
                    if PostQuotesLogic.canContinue(hasMore: hasMore, nextCursor: nextCursor) {
                        Button {
                            Task { await loadMore() }
                        } label: {
                            if loadingMore {
                                ProgressView()
                            } else {
                                Text("Show more quotes")
                            }
                        }
                        .font(.footnote.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .disabled(loadingMore)
                        .accessibilityIdentifier("post.quotes.more")
                    } else if hasMore {
                        // More remain but no usable cursor came back: say
                        // the list is incomplete, never that it is finished.
                        VStack(spacing: ModulaSpacing.sm) {
                            Label("More quotes couldn't be loaded.", systemImage: "exclamationmark.triangle")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                            Button("Retry") { Task { await load() } }
                                .font(.footnote.weight(.semibold))
                                .frame(minHeight: 44)
                                .accessibilityIdentifier("post.quotes.retry")
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, ModulaSpacing.sm)
                    } else if PostQuotesLogic.showsHiddenQuotesNote(loaded: items.count, quoteCount: quoteCount, hasMore: hasMore) {
                        Label("Some quotes aren't visible to you.", systemImage: "lock")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .padding(.vertical, ModulaSpacing.sm)
                    }
                }
            }
            .padding(ModulaSpacing.md)
        }
        .modulaRefreshable { await load() }
        .modulaSoftScrollEdge()
        .navigationTitle("Quotes")
        .task { if items.isEmpty { await load() } }
        .accessibilityIdentifier("post.quotes")
    }

    @ViewBuilder
    private var emptyView: some View {
        switch PostQuotesLogic.emptyPresentation(quoteCount: quoteCount, hasMore: hasMore, nextCursor: nextCursor) {
        case .moreToCheck:
            // The bounded scan found nothing visible yet, but older quotes
            // are still unchecked. Never claim none are visible here.
            ContentUnavailableView {
                Label("More quotes to check", systemImage: "quote.bubble")
            } description: {
                Text("No visible quotes in the part checked so far. There are older quotes still to check.")
            } actions: {
                Button {
                    Task { await loadMore() }
                } label: {
                    if loadingMore {
                        ProgressView()
                    } else {
                        Text("Search older quotes")
                    }
                }
                .disabled(loadingMore)
                .accessibilityIdentifier("post.quotes.more")
            }
            .padding(.top, 40)
        case .couldNotContinue:
            ContentUnavailableView {
                Label("Couldn't finish checking quotes", systemImage: "exclamationmark.triangle")
            } description: {
                Text("There may be more quotes, but the list couldn't continue.")
            } actions: {
                Button("Retry") { Task { await load() } }
                    .accessibilityIdentifier("post.quotes.retry")
            }
            .padding(.top, 40)
        case .noneVisible:
            ContentUnavailableView {
                Label("No quotes you can see", systemImage: "quote.bubble")
            } description: {
                Text("This post has been quoted, but none of those quotes are visible to you.")
            }
            .padding(.top, 40)
        case .noQuotes:
            ContentUnavailableView {
                Label("No quotes yet", systemImage: "quote.bubble")
            } description: {
                Text("Posts that quote this one show up here.")
            }
            .padding(.top, 40)
        }
    }

    @ViewBuilder
    private func failureView(_ failure: PostQuotesLogic.Failure) -> some View {
        switch failure {
        case .notOnThisServer:
            ContentUnavailableView {
                Label("Quotes aren't available yet", systemImage: "quote.bubble")
            } description: {
                Text("This server doesn't have the Quotes list yet. The quote count on the post is still real.")
            }
            .padding(.top, 40)
        case .postUnavailable:
            ContentUnavailableView {
                Label("This post isn't available.", systemImage: "eye.slash")
            }
            .padding(.top, 40)
        case .failed(let message):
            ContentUnavailableView {
                Label("Couldn't load quotes", systemImage: "exclamationmark.triangle")
            } description: {
                Text(message)
            } actions: {
                Button("Retry") { Task { await load() } }
            }
            .padding(.top, 40)
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            let page = try await PostQuotesLogic.followingEmptyPages(startingAt: nil) { cursor in
                try await app.postActions.loadQuotes(postID: postID, cursor: cursor)
            }
            items = page.items
            nextCursor = page.nextCursor
            hasMore = page.hasMore
            quoteCount = page.quoteCount
            failure = nil
        } catch let error as APIError {
            failure = PostQuotesLogic.failure(for: error)
        } catch {
            failure = .failed("Couldn't load quotes. Try again.")
        }
    }

    private func loadMore() async {
        guard PostQuotesLogic.canContinue(hasMore: hasMore, nextCursor: nextCursor), !loadingMore, let cursor = nextCursor else { return }
        loadingMore = true
        defer { loadingMore = false }
        do {
            let page = try await PostQuotesLogic.followingEmptyPages(startingAt: cursor) { cursor in
                try await app.postActions.loadQuotes(postID: postID, cursor: cursor)
            }
            items = PostQuotesLogic.merging(items, page: page.items)
            nextCursor = page.nextCursor
            hasMore = page.hasMore
            quoteCount = page.quoteCount
        } catch {
            // Keep the loaded quotes and the cursor; the button stays
            // for another try, and an empty list stays "more to check".
        }
    }
}
