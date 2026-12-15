import Foundation
import SwiftUI

// Composer Slice D — living attachments and compose once, shape everywhere.
//
// Audit (2026-12-14, native main dc1e62ec, read from the contracts this
// client already speaks; nothing here invents a route):
//
// Living cards. A post body is text, audience, an idempotency key and
// media `content` items only (CreationPayloadEncoder — "No guessed
// keys"). The one living card a post can really carry is a poll: it is
// attached after the post exists (POST /v1/posts/:id/poll, migration
// 137), read back with GET /v1/posts/:id/poll and voted on with
// POST /v1/posts/:id/poll/vote. Channels carry the same poll model
// (POST /v1/channels/:id/messages/:messageId/poll). Everything else
// was checked and omitted rather than faked:
//   - Events exist only inside a community
//     (/v1/communities/:id/events, with a response route); no post,
//     Story, Channel or In-Mail body can reference one.
//   - Places: a location item exists on comments only; post creation
//     has no location field (the decoder reads one if the server ever
//     sends it, which is not a write contract).
//   - Products and module cards: the registry is readable
//     (/v1/registry/products, /v1/registry/modules/:id) and a post
//     decoder tolerates a `module` object, but no create body accepts
//     a product or module reference.
//   - Game invites: GUBIC reads games (/v1/gubic/games); there is no
//     invite or post-reference route.
//   - Notes: Vault Notes are module records behind the module runtime,
//     and community notes are a moderation surface on an existing post
//     (creation still off). Neither is an attachable card.
//   - Calendar: no calendar contract exists in this client at all.
//   - Quote cards: quotes the API sends render, but quote creation is
//     off (PostBackendCapabilities.quotePostCreate).
// So the sheet offers the poll — the real card — and no dead tiles for
// the rest. A server embed field is the prerequisite for each omitted
// card, named in the pull request, not simulated here.
//
// Destinations. Each variant is previewed from the one draft and sent
// only by its own button; nothing multi-posts, and sending one variant
// never consumes the draft or sends another.
//   - Post: the composer's own publish/schedule flow, unchanged, so
//     media upload, the poll attach, the acting identity and the
//     schedule all keep their existing guards.
//   - Story: POST /v1/stories takes one inline photo plus a caption and
//     a visibility (StoryStore.publish). No poll, no video, no Only Me
//     — a draft that would lose something is refused with the reason,
//     never narrowed or widened quietly.
//   - Channel: the real Channels store (#748) -- text and polls only.
//     There is no channel-media upload, so a draft carrying media is
//     refused honestly rather than stripped. Only channels this
//     account owns, only from the primary identity (the repository
//     refuses a non-primary acting identity too), and a poll whose
//     attach fails stays pending against its exact message for the
//     attach-only retry -- never reported as a clean poll.
//   - In-Mail: POST /v1/in-mail to one Modula handle, text only
//     (attachments are off in InMailBackendCapabilities), so media and
//     poll drafts are refused rather than stripped.
//
// No new local data: recipient, subject, channel choice and outcomes
// live in the sheet for its lifetime only, so there is nothing new for
// the account purge to miss. Every send captures the account first and
// publishes no outcome if the account changed underneath it.

enum ComposerDestination: String, CaseIterable, Identifiable, Sendable {
    case post
    case story
    case channel
    case inMail

    var id: String { rawValue }

    var title: String {
        switch self {
        case .post: "Post"
        case .story: "Story"
        case .channel: "Channel"
        case .inMail: "In-Mail"
        }
    }

    var symbol: String {
        switch self {
        case .post: "text.bubble"
        case .story: "circle.dashed"
        case .channel: "megaphone"
        case .inMail: "envelope"
        }
    }
}

/// What one destination would really do with this draft: the preview
/// words, who can see it, anything the person should know before the
/// explicit send, or the honest reason it cannot be sent there.
struct ComposerShapePlan: Equatable, Sendable {
    var destination: ComposerDestination
    var blockedReason: String?
    var audienceLine: String
    var carriedLine: String
    var warnings: [String] = []

    var canSend: Bool { blockedReason == nil }
}

enum ComposerShapePlanner {
    /// The channel message text cap the channel composer already uses.
    static let channelTextLimit = 5_000

    static func plans(
        for draft: CreationDraft,
        postProblem: String?,
        preparingMedia: Bool,
        storyCreate: Bool,
        channelsEnabled: Bool,
        inMailSend: Bool
    ) -> [ComposerShapePlan] {
        ComposerDestination.allCases.map {
            plan($0, draft: draft, postProblem: postProblem, preparingMedia: preparingMedia,
                 storyCreate: storyCreate, channelsEnabled: channelsEnabled, inMailSend: inMailSend)
        }
    }

    static func plan(
        _ destination: ComposerDestination,
        draft: CreationDraft,
        postProblem: String?,
        preparingMedia: Bool,
        storyCreate: Bool,
        channelsEnabled: Bool,
        inMailSend: Bool
    ) -> ComposerShapePlan {
        var result: ComposerShapePlan
        switch destination {
        case .post: result = postPlan(draft, problem: postProblem)
        case .story: result = storyPlan(draft, create: storyCreate)
        case .channel: result = channelPlan(draft, enabled: channelsEnabled)
        case .inMail: result = inMailPlan(draft, send: inMailSend)
        }
        // The composer's own publish gate refuses to publish while media
        // is still being prepared (canPublish), and no destination here
        // may be a way around it: the draft may still be gaining its
        // attachment, so every send waits, not only the post.
        if preparingMedia {
            result.blockedReason = "Your media is still being prepared. Wait for it to finish before sending anywhere, so nothing goes without its attachment."
        }
        // Find 402: the reply limit is a post term. No other
        // destination has a field for it, so a limit the person set is
        // named before the explicit send, never dropped quietly.
        if destination != .post, draft.effectiveReplyPermission != .everyone {
            result.warnings.append("Your reply limit (\(draft.effectiveReplyPermission.title)) belongs to the post. This \(destination.title) has no reply limit, so this send will not carry it.")
        }
        return result
    }

    // MARK: Shared facts

    /// A structured link rides in no create body this client sends, so a
    /// draft carrying one is refused everywhere here instead of the link
    /// quietly staying behind. Links typed into the words are words and
    /// travel as words.
    private static func linkBlock(_ draft: CreationDraft) -> String? {
        draft.link == nil ? nil
            : "This draft carries a structured link, and no destination here can carry it yet. Put the link in your words instead."
    }

    private static func actingBlock(_ draft: CreationDraft, destination: ComposerDestination) -> String? {
        guard draft.actingActorId != nil else { return nil }
        switch destination {
        case .channel:
            return "Channel posts from another identity are paused. Switch to your primary identity to post to a channel."
        case .story, .inMail:
            return "This draft was composed as another identity, and \(destination.title) sending only knows your primary identity. Nothing was sent as the wrong identity."
        case .post:
            return nil
        }
    }

    private static func scheduleWarning(_ draft: CreationDraft) -> [String] {
        draft.scheduledAt == nil ? []
            : ["This sends now. Your scheduled post keeps its own time."]
    }

    /// A media description rides the post body as the attachment's
    /// caption, but neither the Story body (photo, caption, visibility)
    /// nor the Channel media object has a field for it. Sending there is
    /// still the person's choice — refusing would punish writing a
    /// description at all — but it is named before the explicit tap,
    /// never dropped quietly.
    private static func mediaDescriptionWarning(
        for media: CreationMedia?,
        destination: ComposerDestination
    ) -> [String] {
        guard let media, media.hasAltText else { return [] }
        let noun = media.kind == .video ? "video" : "photo"
        return ["The \(noun) description cannot ride on a \(destination.title) yet, so this send will not include it. It stays in your draft, and the post can carry it."]
    }

    static func mediaLine(_ draft: CreationDraft) -> String? {
        guard !draft.media.isEmpty else { return nil }
        let photos = draft.media.filter { $0.kind == .image }.count
        let videos = draft.media.filter { $0.kind == .video }.count
        let other = draft.media.count - photos - videos
        var parts: [String] = []
        if photos > 0 { parts.append(photos == 1 ? "1 photo" : "\(photos) photos") }
        if videos > 0 { parts.append(videos == 1 ? "1 video" : "\(videos) videos") }
        if other > 0 { parts.append(other == 1 ? "1 file" : "\(other) files") }
        return parts.joined(separator: ", ")
    }

    private static func carried(_ draft: CreationDraft, words: Bool = true) -> String {
        var parts: [String] = []
        if words, !draft.trimmedText.isEmpty { parts.append("your words") }
        if let media = mediaLine(draft) { parts.append(media) }
        if draft.poll != nil { parts.append("the poll people can vote on") }
        guard !parts.isEmpty else { return "Nothing yet" }
        return "Carries " + parts.joined(separator: ", ") + "."
    }

    // MARK: Destinations

    private static func postPlan(_ draft: CreationDraft, problem: String?) -> ComposerShapePlan {
        ComposerShapePlan(
            destination: .post,
            blockedReason: linkBlock(draft) ?? problem,
            audienceLine: (draft.scheduledAt == nil
                ? "\(draft.audience.title). \(draft.audience.explanation)"
                : "\(draft.audience.title), at the time you scheduled. \(draft.audience.explanation)") + " Replies: \(draft.effectiveReplyPermission.title).",
            carriedLine: carried(draft)
        )
    }

    /// The Story visibility for a post audience, or nil when there is no
    /// honest equivalent. Stories have no Only Me, and widening a private
    /// draft to Followers is never the planner's choice to make.
    static func storyVisibility(for audience: AudienceSelection) -> String? {
        switch audience {
        case .everyone: "public"
        case .followers: "followers"
        case .onlyMe: nil
        }
    }

    private static func storyPlan(_ draft: CreationDraft, create: Bool) -> ComposerShapePlan {
        let audience = storyVisibility(for: draft.audience)
        let blocked: String?
        if !create {
            blocked = "Story publishing isn't available in this build."
        } else if let reason = actingBlock(draft, destination: .story) ?? linkBlock(draft) {
            blocked = reason
        } else if draft.poll != nil {
            blocked = "A Story cannot carry this poll. The poll stays with your post; remove it to shape a Story."
        } else if draft.media.isEmpty {
            blocked = "A Story needs a photo. Add one to the draft first."
        } else if draft.media.count > 1 {
            blocked = "A Story is one photo. This draft has \(draft.media.count) attachments, and none will be dropped for you."
        } else if draft.media.first?.kind != .image {
            blocked = "Stories take a photo here. This attachment is not a photo."
        } else if audience == nil {
            blocked = "Stories have no Only Me audience, so this private draft was not widened. Change the post audience first if you want a Story."
        } else {
            blocked = nil
        }
        return ComposerShapePlan(
            destination: .story,
            blockedReason: blocked,
            audienceLine: audience == "followers"
                ? "Followers, for as long as Stories last."
                : "Everyone, for as long as Stories last.",
            carriedLine: "Carries the photo"
                + (draft.trimmedText.isEmpty ? "." : ", with your words as its caption."),
            warnings: scheduleWarning(draft)
                + (blocked == nil ? mediaDescriptionWarning(for: draft.media.first, destination: .story) : [])
        )
    }

    /// The draft poll as the channel poll model, on the same limits the
    /// channel composer enforces (2–4 options, closes within a week).
    /// The duration is capped exactly as the post poll create caps it, so
    /// a seven-day poll cannot trip the server's window on clock skew.
    static func channelPoll(for draft: CreationDraft, now: Date = Date()) -> ChannelPollDraft? {
        guard let poll = draft.poll else { return nil }
        let hours = min(max(poll.durationHours, 1), 167)
        return ChannelPollDraft(
            question: poll.question,
            options: poll.options.map(\.text),
            closesAt: now.addingTimeInterval(TimeInterval(hours * 3_600))
        )
    }

    private static func channelPlan(_ draft: CreationDraft, enabled: Bool) -> ComposerShapePlan {
        let blocked: String?
        if !enabled {
            blocked = "Channels aren't enabled in this build."
        } else if let reason = actingBlock(draft, destination: .channel) ?? linkBlock(draft) {
            blocked = reason
        } else if !draft.media.isEmpty {
            // The real Channels store posts text and polls only; there
            // is no channel-media upload to send this through.
            blocked = "Channels take words and polls here — there is no channel media upload yet, so the attachments would be left behind. Nothing was stripped for you. The post can carry them."
        } else if draft.trimmedText.count > channelTextLimit {
            blocked = "Channel messages hold up to \(channelTextLimit) characters. This draft is longer, and it will not be cut for you."
        } else if let poll = draft.poll, !draft.trimmedText.isEmpty,
                  draft.trimmedText != poll.question.trimmingCharacters(in: .whitespacesAndNewlines) {
            // A channel poll's message is its question (postPoll posts
            // the question, then attaches), so different words would
            // be dropped quietly. Refuse instead.
            blocked = "A channel poll's message is its question, so your other words would be left behind. The post can carry both; clear the words to shape the poll alone."
        } else if let poll = channelPoll(for: draft), !poll.isValid {
            blocked = "Finish the poll first — a question and at least two different options."
        } else if draft.trimmedText.isEmpty, draft.poll == nil {
            blocked = "Write something first."
        } else {
            blocked = nil
        }
        var warnings = scheduleWarning(draft)
        if draft.audience != .everyone {
            warnings.append("Wider than your post audience: a channel is public, whatever the post is set to.")
        }
        return ComposerShapePlan(
            destination: .channel,
            blockedReason: blocked,
            audienceLine: "Public channel — followers and visitors can read it.",
            carriedLine: carried(draft),
            warnings: warnings
        )
    }

    private static func inMailPlan(_ draft: CreationDraft, send: Bool) -> ComposerShapePlan {
        let blocked: String?
        if !send {
            blocked = "In-Mail sending isn't available in this build."
        } else if let reason = actingBlock(draft, destination: .inMail) ?? linkBlock(draft) {
            blocked = reason
        } else if draft.poll != nil {
            blocked = "In-Mail cannot carry a poll. The poll stays with your post."
        } else if !draft.media.isEmpty {
            blocked = "In-Mail attachments aren't available yet, so the attachments would be left behind. Nothing was stripped for you."
        } else if draft.trimmedText.isEmpty {
            blocked = "Write something first."
        } else {
            blocked = nil
        }
        return ComposerShapePlan(
            destination: .inMail,
            blockedReason: blocked,
            audienceLine: "One person — the handle you name below. Nobody else.",
            carriedLine: "Carries your words as the message, under a subject you can change.",
            warnings: scheduleWarning(draft)
        )
    }

    /// The subject the sheet starts from: the draft's first line, inside
    /// the subject limit InMailValidation enforces. It is a starting
    /// point in an editable field, never sent unseen.
    static func suggestedSubject(for draft: CreationDraft) -> String {
        let firstLine = draft.trimmedText
            .split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        return String(firstLine.trimmingCharacters(in: .whitespaces).prefix(180))
    }
}

// MARK: - The sheet

/// Compose once, shape everywhere. One card per destination, each with
/// its own preview, audience and explicit send. `onPost` is the
/// composer's own publish flow; `onAddPoll` returns to the composer with
/// the real poll editor open, because the poll is the one living card a
/// post can carry today (see the audit at the top of this file).
struct ComposerShapeEverywhereSheet: View {
    var store: CreationStudioStore
    /// The composer's one publish funnel: identity guard, privacy
    /// preflight, description reminder. Never the raw publish.
    var onPost: () -> Void
    var postIdentityProblem: () -> String? = { nil }
    /// The composer's on-device privacy preflight, judged for the
    /// destination. Story, Channel and In-Mail sends ask the same
    /// question the post asks; the description reminder is post-only
    /// because the post is the one body a description can ride on
    /// (a Story names that loss in its plan, Channel/In-Mail refuse
    /// media outright).
    var privacyFindings: (ComposerDestination) -> [ComposerPrivacyPreflight.Finding] = { _ in [] }
    var onAddPoll: () -> Void

    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss

    @State private var recipient = ""
    @State private var subject = ""
    @State private var subjectSeeded = false
    @State private var selectedChannelID: String?
    @State private var channelsLoaded = false
    @State private var busy: ComposerDestination?
    @State private var outcomes: [ComposerDestination: String] = [:]
    @State private var failures: [ComposerDestination: String] = [:]
    @State private var pendingPreflight: ComposerDestination?
    @State private var preflightFindings: [ComposerPrivacyPreflight.Finding] = []

    private var draft: CreationDraft { store.draft }

    private var plans: [ComposerShapePlan] {
        ComposerShapePlanner.plans(
            for: draft,
            postProblem: postIdentityProblem() ?? store.validation?.accessibilityHint,
            preparingMedia: store.preparingMedia,
            storyCreate: app.stories.capabilities.create,
            channelsEnabled: ChannelAPIFeatureFlags.isEnabled,
            inMailSend: app.inMail.capabilities.send
        )
    }

    /// Only channels this account owns: the real store's owned list,
    /// owner-checked again, never a guessed can-post flag.
    private var postableChannels: [BroadcastChannel] {
        app.channels.listState(for: .owned).channels.filter(\.isOwner)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: ModulaSpacing.lg) {
                    Text("One draft, shaped for each place. Nothing sends until you tap its own button, and sending one never sends another or uses up the draft.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    livingCard
                    ForEach(plans, id: \.destination) { plan in
                        destinationCard(plan)
                    }
                }
                .padding(.horizontal, ModulaLayout.contentInset)
                .padding(.vertical, ModulaSpacing.md)
            }
            .navigationTitle("Shape everywhere")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("compose.shape.done")
                }
            }
        }
        .accessibilityIdentifier("compose.shape.sheet")
        .confirmationDialog("Privacy check", isPresented: Binding(
            get: { pendingPreflight != nil },
            set: { if !$0 { pendingPreflight = nil } }
        ), titleVisibility: .visible) {
            Button("Send Anyway") {
                if let destination = pendingPreflight {
                    pendingPreflight = nil
                    // begin() re-guards account, identity, media
                    // preparation and the plan itself at the send.
                    Task { await send(destination) }
                }
            }
            Button("Review Draft", role: .cancel) { pendingPreflight = nil }
        } message: {
            Text(preflightFindings.map { $0.title + ". " + $0.detail }.joined(separator: "\n\n"))
        }
        .task {
            if !subjectSeeded {
                subjectSeeded = true
                subject = ComposerShapePlanner.suggestedSubject(for: draft)
            }
            guard ChannelAPIFeatureFlags.isEnabled, draft.actingActorId == nil else {
                channelsLoaded = true
                return
            }
            let account = draft.accountID
            await app.channels.refreshList(.owned)
            guard app.auth.account?.accountId == account else { return }
            channelsLoaded = true
            if selectedChannelID == nil { selectedChannelID = postableChannels.first?.id }
        }
    }

    // MARK: Living card

    @ViewBuilder
    private var livingCard: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            Label("Living card", systemImage: "chart.bar.fill")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            if let poll = draft.poll {
                pollPreview(poll)
                Text("People vote on this where it lands — on the post, or in the channel. Results are the server's, never a picture of a poll.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else if store.capabilities.pollPost {
                Text("A poll is the card a post can really carry today: people vote on it in place. Events, places, products, games, notes and modules have no way to ride on a post yet, so they are not offered as pictures of cards.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Button("Add a poll") {
                    dismiss()
                    onAddPoll()
                }
                .buttonStyle(.modulaPrimary)
                .accessibilityIdentifier("compose.shape.addPoll")
            } else {
                Text("Polls aren't available in this build, and no other card can ride on a post yet.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(ModulaSpacing.md)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous))
    }

    private func pollPreview(_ poll: PollDraft) -> some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
            Text(poll.question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                 ? "Poll question not written yet" : poll.question)
                .font(.body.weight(.semibold))
            ForEach(poll.options.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) { option in
                Text(option.text)
                    .font(.subheadline)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, ModulaSpacing.sm)
                    .padding(.vertical, ModulaSpacing.xs)
                    .background(Color.primary.opacity(0.07), in: Capsule())
            }
            Text("Open for \(min(max(poll.durationHours, 1), 167)) hours from sending. One vote each.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Poll preview. \(poll.question)")
    }

    // MARK: Destination cards

    @ViewBuilder
    private func destinationCard(_ plan: ComposerShapePlan) -> some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            Label(plan.destination.title, systemImage: plan.destination.symbol)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            preview(plan.destination)
            Text(plan.carriedLine)
                .font(.footnote)
            Text(plan.audienceLine)
                .font(.footnote)
                .foregroundStyle(.secondary)
            ForEach(plan.warnings, id: \.self) { warning in
                Label(warning, systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if let reason = plan.blockedReason {
                Text(reason)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("compose.shape.\(plan.destination.rawValue).blocked")
            } else {
                controls(plan.destination)
            }
            if let outcome = outcomes[plan.destination] {
                Label(outcome, systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.semibold))
                    .accessibilityIdentifier("compose.shape.\(plan.destination.rawValue).sent")
            }
            if let failure = failures[plan.destination] {
                Text(failure)
                    .font(.subheadline)
                    .foregroundStyle(Color.red)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(ModulaSpacing.md)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: ModulaRadius.large, style: .continuous))
    }

    /// The real words this destination would receive. A bare poll shows
    /// its question, because that is the text the publish flow sends.
    @ViewBuilder
    private func preview(_ destination: ComposerDestination) -> some View {
        let words = draft.trimmedText.isEmpty
            ? (draft.poll?.question.trimmingCharacters(in: .whitespacesAndNewlines) ?? "")
            : draft.trimmedText
        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
            if destination == .inMail, !subject.trimmingCharacters(in: .whitespaces).isEmpty {
                Text(subject).font(.body.weight(.semibold))
            }
            if !words.isEmpty {
                Text(words)
                    .font(.body)
                    .lineLimit(destination == .story ? 4 : 8)
            }
            if let media = ComposerShapePlanner.mediaLine(draft) {
                Label(media, systemImage: "photo.on.rectangle")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            if let poll = draft.poll, destination == .post || destination == .channel {
                pollPreview(poll)
            }
            if words.isEmpty, draft.media.isEmpty, draft.poll == nil {
                Text("The draft is empty.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func controls(_ destination: ComposerDestination) -> some View {
        switch destination {
        case .post:
            Button(draft.scheduledAt == nil ? "Post this" : "Schedule this post") {
                guard !store.preparingMedia else { return }
                dismiss()
                onPost()
            }
            .buttonStyle(.modulaPrimary)
            .disabled(busy != nil || draft.isPublishing || store.preparingMedia)
            .accessibilityIdentifier("compose.shape.post.send")
        case .story:
            sendButton("Share this Story", destination: .story)
        case .channel:
            if !channelsLoaded {
                ProgressView("Finding your channels…")
            } else if postableChannels.isEmpty {
                Text("You do not own any channel yet. Create one in Channels first.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                Picker("Channel", selection: $selectedChannelID) {
                    ForEach(postableChannels) { channel in
                        Text(channel.title).tag(Optional(channel.id))
                    }
                }
                .accessibilityIdentifier("compose.shape.channel.picker")
                if let selectedChannelID, let pending = app.channels.pendingPolls[selectedChannelID] {
                    Text("A poll question is live in this channel as text, but its poll did not attach.\(pending.lastError.isEmpty ? "" : " " + pending.lastError) Retrying attaches the poll to that exact message — the question is never posted again.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Button("Retry poll attach") {
                        Task { await retryChannelPoll(channelID: selectedChannelID) }
                    }
                    .buttonStyle(.modulaPrimary)
                    .disabled(busy != nil)
                    .accessibilityIdentifier("compose.shape.channel.retryPoll")
                } else {
                    sendButton("Post to this channel", destination: .channel)
                        .disabled(selectedChannelID == nil)
                }
            }
        case .inMail:
            TextField("Handle, without the @", text: $recipient)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier("compose.shape.inMail.recipient")
            TextField("Subject", text: $subject)
                .accessibilityIdentifier("compose.shape.inMail.subject")
            sendButton("Send this In-Mail", destination: .inMail)
        }
    }

    private func sendButton(_ title: String, destination: ComposerDestination) -> some View {
        Button {
            requestSend(destination)
        } label: {
            if busy == destination {
                ProgressView()
            } else {
                Text(outcomes[destination] == nil ? title : title + " again")
            }
        }
        .buttonStyle(.modulaPrimary)
        .disabled(busy != nil || store.preparingMedia)
        .accessibilityIdentifier("compose.shape.\(destination.rawValue).send")
    }

    /// Identity and account first, then the privacy preflight, then
    /// the send -- the post funnel's order, for every destination.
    private func requestSend(_ destination: ComposerDestination) {
        guard busy == nil else { return }
        if let problem = sendIdentityProblem() {
            failures[destination] = problem
            return
        }
        preflightFindings = privacyFindings(destination)
        if preflightFindings.isEmpty {
            Task { await send(destination) }
        } else {
            pendingPreflight = destination
        }
    }

    private func send(_ destination: ComposerDestination) async {
        switch destination {
        case .post: break // The post goes through onPost's funnel only.
        case .story: await sendStory()
        case .channel: await sendChannel()
        case .inMail: await sendInMail()
        }
    }

    /// These sends go now, so the schedule rule does not apply; the
    /// account and the acting identity must still be the draft's.
    private func sendIdentityProblem() -> String? {
        ComposerIdentityGuard.problem(
            for: draft,
            context: ComposerIdentityContext(accountID: app.auth.account?.accountId,
                                             actorID: app.actingActor.actingActorId),
            scheduled: false)?.message
    }

    // MARK: Sends

    /// The account this sheet's draft belongs to, checked before a send
    /// starts and before its outcome is shown. A switched account gets
    /// neither the send nor the previous account's result.
    private func accountStillCurrent(_ account: String) -> Bool {
        !account.isEmpty && app.auth.account?.accountId == account
    }

    private func begin(_ destination: ComposerDestination) -> String? {
        // The planner already blocks every card while media prepares;
        // this is the same gate at the send itself, so a preparation
        // that starts after the card was drawn still cannot be bypassed.
        guard !store.preparingMedia else {
            failures[destination] = "Your media is still being prepared, so nothing was sent."
            return nil
        }
        if let problem = sendIdentityProblem() {
            failures[destination] = problem
            return nil
        }
        if let reason = plans.first(where: { $0.destination == destination })?.blockedReason {
            failures[destination] = reason
            return nil
        }
        let account = draft.accountID
        guard busy == nil, accountStillCurrent(account) else {
            failures[destination] = "The account changed, so nothing was sent. Your draft is safe."
            return nil
        }
        busy = destination
        failures[destination] = nil
        return account
    }

    private func finish(_ destination: ComposerDestination, account: String, outcome: String?, failure: String?) {
        busy = nil
        guard accountStillCurrent(account) else {
            outcomes[destination] = nil
            failures[destination] = "The account changed while this was sending, so its result is not shown here."
            return
        }
        if let outcome { outcomes[destination] = outcome }
        failures[destination] = failure
    }

    private func sendStory() async {
        guard let account = begin(.story) else { return }
        guard let media = draft.media.first,
              let visibility = ComposerShapePlanner.storyVisibility(for: draft.audience) else {
            finish(.story, account: account, outcome: nil, failure: "This draft cannot be a Story any more. Nothing was sent.")
            return
        }
        do {
            guard let data = try app.draftMedia.read(media), !data.isEmpty else {
                finish(.story, account: account, outcome: nil,
                       failure: "The photo is not on this device any more, so the Story was not sent. Your draft is safe.")
                return
            }
            // The story pipeline's own preparation: the bitmap round-trip
            // strips location and camera metadata before anything leaves.
            let image = try await MediaPreparation.jpegStrippingMetadata(data)
            guard accountStillCurrent(account) else {
                finish(.story, account: account, outcome: nil, failure: nil)
                return
            }
            let caption = draft.trimmedText.isEmpty ? nil : draft.trimmedText
            let shared = await app.stories.publish(image: image, caption: caption, visibility: visibility)
            finish(.story, account: account,
                   outcome: shared ? "Story shared. The draft is still here." : nil,
                   failure: shared ? nil : (app.stories.actionError ?? "Couldn't share your story. Try again."))
        } catch {
            finish(.story, account: account, outcome: nil,
                   failure: "That photo could not be prepared as a Story. Nothing was sent.")
        }
    }

    private func sendChannel() async {
        guard let account = begin(.channel) else { return }
        guard let channelID = selectedChannelID,
              let channel = postableChannels.first(where: { $0.id == channelID }) else {
            finish(.channel, account: account, outcome: nil, failure: "Choose a channel first.")
            return
        }
        // Text and polls only, through the real store. The plan in
        // begin() already refused media, a non-primary draft and
        // words a poll message would drop; the repository refuses a
        // non-primary acting identity at the request itself.
        if let poll = ComposerShapePlanner.channelPoll(for: draft) {
            let hours = min(max(draft.poll?.durationHours ?? 24, 1), 167)
            let result = await app.channels.postPoll(
                channelID: channel.id, draft: poll,
                duration: TimeInterval(hours * 3_600))
            guard accountStillCurrent(account) else {
                finish(.channel, account: account, outcome: nil, failure: nil)
                return
            }
            switch result {
            case .posted:
                finish(.channel, account: account,
                       outcome: "Poll posted to \(channel.title). The draft is still here.", failure: nil)
            case .attachFailed:
                // Never a clean poll: the question is live as text and
                // the poll stays pending for the attach-only retry.
                finish(.channel, account: account, outcome: nil,
                       failure: "The question is live in \(channel.title) as text, but the poll did not attach. Retry the attach above — the question will not be posted again.")
            case .failed:
                finish(.channel, account: account, outcome: nil,
                       failure: app.channels.actionError ?? "Could not post to the channel. Try again.")
            }
            return
        }
        let posted = await app.channels.postText(channelID: channel.id, text: draft.trimmedText)
        finish(.channel, account: account,
               outcome: posted ? "Posted to \(channel.title). The draft is still here." : nil,
               failure: posted ? nil : (app.channels.actionError ?? "Could not post to the channel. Try again."))
    }

    private func retryChannelPoll(channelID: String) async {
        guard busy == nil else { return }
        if let problem = sendIdentityProblem() {
            failures[.channel] = problem
            return
        }
        let account = draft.accountID
        guard accountStillCurrent(account),
              postableChannels.contains(where: { $0.id == channelID }) else {
            failures[.channel] = "The account or channel changed, so nothing was sent. Your draft is safe."
            return
        }
        busy = .channel
        failures[.channel] = nil
        let attached = await app.channels.retryPendingPoll(channelID: channelID)
        finish(.channel, account: account,
               outcome: attached ? "Poll attached. The draft is still here." : nil,
               failure: attached ? nil
                   : (app.channels.pendingPolls[channelID]?.lastError
                      ?? "The poll still did not attach. The question stays as text."))
    }

    private func sendInMail() async {
        guard let account = begin(.inMail) else { return }
        let handle = recipient.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "@"))
        let mail = InMailDraft(toHandle: handle, subject: subject.trimmingCharacters(in: .whitespacesAndNewlines),
                               body: draft.trimmedText)
        if let problem = InMailValidation.recipient(mail.toHandle)
            ?? InMailValidation.subject(mail.subject)
            ?? InMailValidation.body(mail.body) {
            finish(.inMail, account: account, outcome: nil, failure: problem)
            return
        }
        do {
            // The repository route directly, not InMailStore.draft: the
            // person's own half-written In-Mail must never be overwritten
            // or cleared by a send from the composer.
            _ = try await GreenfieldInMailRepository(client: app.client).send(mail)
            finish(.inMail, account: account,
                   outcome: "In-Mail sent to @\(handle). The draft is still here.",
                   failure: nil)
        } catch let api as APIError {
            finish(.inMail, account: account, outcome: nil, failure: api.userFacingMessage)
        } catch {
            finish(.inMail, account: account, outcome: nil, failure: "Couldn't send message. Your draft is safe.")
        }
    }
}
