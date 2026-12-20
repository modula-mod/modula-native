import SwiftUI

// MARK: - P15: Community Notes display + rating UI
//
// The card renders only a note the server marks shown — the bridging rule (raters
// across viewpoints agreed it is helpful) is decided server-side; the client
// never promotes a note on its own. Rating is the X three-way scale; the
// composer is the "Add a Community Note" sheet opened from the post menu.
// Rating + creation are gated on `PostBackendCapabilities.communityNotesRate` /
// `.communityNotesCreate` (off until Greenfield ships the endpoints — see
// docs/server-needs/p15-community-notes.md).

/// The shown community note under a post's text, with the helpfulness rating.
/// Renders nothing when the post carries no shown note.
struct CommunityNoteCard: View {
    let post: SocialPost
    @State private var localNote: CommunityNote
    @State private var localRatingInFlight = false
    /// Hoisted above the swipe's conditional where a swipe modifier
    /// stands there, the optimistic copy and the in-flight flag
    /// together: the liquid metal remounts the card, and a rating
    /// must neither revert under the finger nor become tappable
    /// again while its request is still out. The request's own
    /// completion writes the same box, so it lands on the remounted
    /// card (see `PostCardSwipeState`).
    @Environment(\.modulaPostCardSwipeState) private var swipeState
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(post: SocialPost, note: CommunityNote) {
        self.post = post
        self._localNote = State(initialValue: note)
    }

    private var note: CommunityNote {
        get {
            // Only this note's copy: a different note arriving on
            // the post is drawn as sent, never as the old rating.
            if let held = swipeState?.communityNotesByID[localNote.id] { return held }
            return localNote
        }
        nonmutating set {
            if let swipeState { swipeState.communityNotesByID[newValue.id] = newValue }
            else { localNote = newValue }
            // The local copy stays the identity the held copy is
            // judged against, so a fresh note from the post is
            // recognised as this card's note from then on.
            if localNote.id != newValue.id { localNote = newValue }
        }
    }

    private var ratingInFlight: Bool {
        get {
            if let swipeState { return swipeState.communityNoteRatingsInFlight.contains(localNote.id) }
            return localRatingInFlight
        }
        nonmutating set {
            if let swipeState {
                if newValue { swipeState.communityNoteRatingsInFlight.insert(localNote.id) }
                else { swipeState.communityNoteRatingsInFlight.remove(localNote.id) }
            } else { localRatingInFlight = newValue }
        }
    }

    private var canRate: Bool { app.postActions.capabilities.communityNotesRate && app.auth.isSignedIn }

    var body: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
            header
            Text(note.text)
                .font(.subheadline)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            sourcesView
            if canRate {
                Text("Rate this note")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.top, ModulaSpacing.xxs)
                ratingRow
            }
            Text(footer)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(ModulaSpacing.sm)
        .modulaPostInnerSurface(in: RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous))
        .onChange(of: post.communityNote) { _, fresh in if let fresh, fresh.id != localNote.id || !ratingInFlight { note = fresh } }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("post.community-note.\(post.id)")
    }

    private var header: some View {
        HStack(spacing: ModulaSpacing.xs) {
            Image(systemName: "megaphone")
                .font(.subheadline.weight(.semibold))
                .accessibilityHidden(true)
            Text("Community note")
                .font(.subheadline.weight(.semibold))
            Spacer()
            if let createdAt = note.createdAt {
                Text(ModulaTimeFormat.short(createdAt))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Community note")
    }

    @ViewBuilder
    private var sourcesView: some View {
        if !note.sources.isEmpty {
            VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
                ForEach(note.sources.prefix(3), id: \.self) { url in
                    Link(destination: url) {
                        HStack(spacing: ModulaSpacing.xxs) {
                            Image(systemName: "link")
                                .font(.caption)
                                .accessibilityHidden(true)
                            Text(url.host ?? url.absoluteString)
                                .font(.caption)
                                .lineLimit(1)
                        }
                        .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var ratingRow: some View {
        HStack(spacing: ModulaSpacing.xs) {
            ForEach(CommunityNoteRating.allCases, id: \.self) { value in
                ratingButton(value)
            }
        }
    }

    private func ratingButton(_ value: CommunityNoteRating) -> some View {
        let mine = note.viewerRating == value
        return Button { rate(value) } label: {
            HStack(spacing: ModulaSpacing.xxs) {
                if mine {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.caption)
                        .accessibilityHidden(true)
                }
                Text(value.label)
                    .font(.footnote.weight(mine ? .semibold : .regular))
                    .lineLimit(1)
            }
            .padding(.horizontal, ModulaSpacing.sm)
            .frame(minHeight: 32)
            .background(
                Color.primary.opacity(mine ? 0.16 : 0.06),
                in: RoundedRectangle(cornerRadius: ModulaRadius.control, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: ModulaRadius.control, style: .continuous)
                    .strokeBorder(Color.primary.opacity(mine ? 0.4 : 0.15), lineWidth: 1)
            }
        }
        .buttonStyle(ModulaPressStyle())
        .disabled(!canRate || ratingInFlight || mine)
        .accessibilityLabel("Rate this note \(value.label.lowercased())")
        .accessibilityIdentifier("post.community-note.rate.\(value.rawValue)")
    }

    private var footer: String {
        var parts = ["Rated helpful by raters across different viewpoints"]
        if note.totalRatings > 0 {
            var counts: [String] = []
            if note.helpfulCount > 0 { counts.append(note.helpfulCount == 1 ? "1 helpful" : "\(note.helpfulCount) helpful") }
            if note.somewhatHelpfulCount > 0 { counts.append("\(note.somewhatHelpfulCount) somewhat helpful") }
            if note.notHelpfulCount > 0 { counts.append("\(note.notHelpfulCount) not helpful") }
            if !counts.isEmpty { parts.append(counts.joined(separator: " · ")) }
        }
        if !canRate {
            parts.append("Rating isn't available yet")
        }
        return parts.joined(separator: " · ")
    }

    private func rate(_ rating: CommunityNoteRating) {
        guard canRate, !ratingInFlight, rating != note.viewerRating else { return }
        let before = note
        ratingInFlight = true
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.3)) { note = note.withRating(rating) }
        HapticEngine.shared.play(.selection)
        Task {
            let fresh = await app.postActions.rateCommunityNote(post, note: before, rating: rating)
            let result = fresh ?? before
            // Keyed write first, and only touch the drawn note if
            // this row still shows it: a structural row handed
            // another post mid-request must not be pulled back to
            // the old note by this completion.
            swipeState?.communityNotesByID[result.id] = result
            if localNote.id == before.id {
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.3)) { note = result }
            }
            if fresh == nil {
                HapticEngine.shared.play(.failure)
                ModulaToastCenter.shared.show("Couldn't record your rating", symbol: "exclamationmark.triangle")
            }
            if let swipeState { swipeState.communityNoteRatingsInFlight.remove(before.id) }
            else if localNote.id == before.id { localRatingInFlight = false }
        }
    }
}

// MARK: - Composer

/// "Add a Community Note" sheet, opened from the post menu (`community-note`
/// action). A fresh note needs more ratings before it is shown — the sheet says
/// so plainly, so the writer is not surprised when it does not appear at once.
struct CommunityNoteComposerView: View {
    let postID: String

    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var text = ""
    @State private var sourceText = ""
    @State private var submitting = false
    @State private var error: String?
    @State private var eligibility: CommunityNoteEligibility?

    /// X parity: community notes are capped at 1,000 characters.
    static let maxLength = 1_000

    private var post: SocialPost? { app.postActions.cachedPost(id: postID) }

    private var trimmedText: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var canSubmit: Bool {
        !trimmedText.isEmpty && !submitting && app.postActions.capabilities.communityNotesCreate
            && eligibility?.canContribute != false
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: ModulaSpacing.md) {
                    if let post {
                        postContext(post)
                    }
                    Text("Add context readers might find helpful. Notes only appear when raters across different viewpoints agree they are helpful.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    ZStack(alignment: .topLeading) {
                        if text.isEmpty {
                            Text("Add context, with sources where you can…")
                                .font(.body)
                                .foregroundStyle(.tertiary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 10)
                        }
                        TextEditor(text: $text)
                            .font(.body)
                            .frame(minHeight: 140)
                            .scrollContentBackground(.hidden)
                            .onChange(of: text) { _, new in
                                if new.count > Self.maxLength { text = String(new.prefix(Self.maxLength)) }
                            }
                            .accessibilityLabel("Community note text")
                    }
                    .padding(ModulaSpacing.xs)
                    .background(
                        Color.primary.opacity(0.05),
                        in: RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous)
                    )
                    HStack {
                        Spacer()
                        Text("\(text.count) / \(Self.maxLength)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    TextField("Source link (optional)", text: $sourceText)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                        .autocorrectionDisabled()
                        .padding(ModulaSpacing.sm)
                        .background(
                            Color.primary.opacity(0.05),
                            in: RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous)
                        )
                        .accessibilityLabel("Source link, optional")
                    if let error {
                        Text(error)
                            .font(.subheadline)
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Button { submit() } label: {
                        Text(submitting ? "Posting…" : "Post note")
                            .font(.headline)
                            .frame(maxWidth: .infinity, alignment: .center)
                            .frame(minHeight: 48)
                            .background(
                                Color.primary.opacity(0.08),
                                in: RoundedRectangle(cornerRadius: ModulaRadius.tile, style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(!canSubmit)
                    .opacity(canSubmit ? 1 : 0.5)
                    .accessibilityIdentifier("community-note.submit")
                    if let reason = eligibility?.userFacingReason {
                        Text(reason)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if !app.postActions.capabilities.communityNotesCreate {
                        Text("Community Notes aren't available yet.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(ModulaSpacing.md)
            }
            .navigationTitle("Add a Community Note")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .task { eligibility = await app.postActions.communityNoteEligibility() }
        .accessibilityIdentifier("community-note.composer")
    }

    private func postContext(_ post: SocialPost) -> some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
            if let author = post.author {
                Text(author.displayName)
                    .font(.subheadline.weight(.semibold))
            }
            if let text = post.text, !text.isEmpty {
                Text(text)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(4)
            }
        }
        .padding(ModulaSpacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color.primary.opacity(0.05),
            in: RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous)
        )
    }

    private func submit() {
        guard let post, canSubmit else { return }
        // The server rejects non-https sources (400) — catch it here with a
        // plain message instead of a failed submit.
        let rawSource = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !rawSource.isEmpty {
            guard let url = URL(string: rawSource), url.scheme == "https", url.host != nil else {
                error = "Source links must start with https://"
                HapticEngine.shared.play(.failure)
                return
            }
        }
        submitting = true
        error = nil
        let sources = [rawSource]
            .filter { !$0.isEmpty }
            .compactMap(URL.init(string:))
        Task {
            if await app.postActions.createCommunityNote(post, text: trimmedText, sources: sources) != nil {
                HapticEngine.shared.play(.success)
                ModulaToastCenter.shared.show("Note posted", symbol: "megaphone")
                dismiss()
            } else {
                error = app.postActions.lastError ?? "Could not post your note."
                HapticEngine.shared.play(.failure)
            }
            submitting = false
        }
    }
}
