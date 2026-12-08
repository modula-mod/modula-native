import SwiftUI

// MARK: - P16 In-feed Moliboo assistant (native surfaces, design §5)
//
// The assistant is the user's own Moliboo — addressed by name, never a
// generic "AI" bot (§5.4). Entry points live where the content is
// (§5.1): the post menu ("Ask <name>"), the post detail thread view
// (Summarise chip + summary card + Ask), and the composer ("Help me
// write this"). There is no AI tab and no floating bot button.
//
// Every surface is capability-gated (§5.3): the shared centre loads
// GET /v1/ai/in-feed/capability and executions are offered only when
// the server says the assistant can really answer. When it cannot,
// the surfaces show the honest reason — cloud opt-in (§6.3, default
// off), no Moliboo born yet, quota used up, or the gateway
// unavailable — never a canned or sample answer. In the
// cloud-opt-in-required state (the default) and the not-born state
// the entry points still render, leading to the explanation (and the
// one-tap opt-in) instead of disappearing; genuinely unavailable
// states (gateway disabled, no model) explain without offering an
// action that cannot work. The opt-in is reversible from these same
// surfaces: turning cloud AI off refreshes the capability at once,
// and the entry points stop offering executions.

struct InFeedAskRequest: Identifiable, Sendable {
    let id: String
    let post: SocialPost

    init(post: SocialPost) {
        self.id = post.id + ":" + UUID().uuidString
        self.post = post
    }
}

@MainActor
@Observable
final class InFeedAssistantCenter {
    static let shared = InFeedAssistantCenter()

    private(set) var capability: InFeedCapability?
    private(set) var capabilityLoaded = false
    var askRequest: InFeedAskRequest?

    /// Per-session summary cache (design §4.4): summaries are computed
    /// per user on the server and never shared; the client may cache
    /// one for the session, keyed by the thread version it summarised.
    private var summaryCache: [String: InFeedSummary] = [:]

    private var loadingCapability = false

    var molibooName: String { capability?.molibooName ?? "Moliboo" }
    var isAvailable: Bool { capability?.available == true }

    /// The cloud opt-in state (§5.3 point 3, §6.3): the default state,
    /// because allowRemoteCloud defaults to false server-side. Entry
    /// points must render in this state — leading to the opt-in
    /// surface — or the user could never reach and complete opt-in.
    var needsCloudOptIn: Bool { capabilityLoaded && capability?.state == .cloudOptInRequired }

    /// No companion born yet (§4.5.7): entry points render as the
    /// honest Genesis indication instead of an Ask that cannot work.
    var needsMolibooBirth: Bool { capabilityLoaded && capability?.state == .notBorn }

    /// Whether an entry point should render at all: executions when
    /// ready, the opt-in / not-born explanation routes in those two
    /// states, and nothing in the genuinely unavailable states
    /// (gateway-disabled, no-model-available, unknown, not loaded) —
    /// those explain inside the surfaces that are already open, and
    /// offer no action that cannot work.
    var showsEntryPoint: Bool { isAvailable || needsCloudOptIn || needsMolibooBirth }

    /// The entry-point label for the current state: the Moliboo is
    /// asked by name when it can answer or could after opt-in; in the
    /// not-born state the honest label is the Genesis entry.
    var entryPointLabel: String {
        needsMolibooBirth ? "Meet your Moliboo" : "Ask \(molibooName)"
    }

    func loadCapability(client: GreenfieldClient) async {
        guard !loadingCapability else { return }
        loadingCapability = true
        defer { loadingCapability = false }
        do {
            capability = try await InFeedAssistantAPI(client: client).capability()
        } catch {
            capability = nil
        }
        capabilityLoaded = true
    }

    func refreshCapability(client: GreenfieldClient) async {
        capabilityLoaded = false
        await loadCapability(client: client)
    }

    func ask(post: SocialPost) {
        askRequest = InFeedAskRequest(post: post)
    }

    func cachedSummary(postID: String, replyCount: Int) -> InFeedSummary? {
        summaryCache[postID + "|" + String(replyCount)]
    }

    func storeSummary(_ summary: InFeedSummary, postID: String, replyCount: Int) {
        summaryCache[postID + "|" + String(replyCount)] = summary
    }
}

/// Root-level host: loads the capability once the account is known and
/// presents the Ask conversation sheet from anywhere (post menu, feed
/// card, post detail).
struct InFeedAssistantHost: View {
    @Environment(AppEnvironment.self) private var app
    @State private var center = InFeedAssistantCenter.shared

    var body: some View {
        Color.clear
            .task(id: app.auth.account?.accountId) {
                guard app.auth.account != nil else { return }
                await center.loadCapability(client: app.client)
            }
            .sheet(item: Binding(
                get: { center.askRequest },
                set: { center.askRequest = $0 }
            )) { request in
                Group {
                    ModulaSheet(sizing: .form) {
                        InFeedAskView(post: request.post)
                    }
                }
                .modulaSheetStyle()
            }
    }
}

/// The honest capability states (§5.3, §6.3): explains why the
/// assistant can or cannot answer and, for the cloud opt-in, offers
/// the one-tap enable naming what will be sent for THIS surface —
/// a question and the post on the Ask and Summarise surfaces, the
/// user's draft on the caption surface. The opt-in is reversible
/// here too (§6.3): when cloud AI is on, the ready state offers the
/// opt-out, which calls setAllowRemoteCloud with false; the hosts
/// refresh the capability straight away, so the entry points stop
/// offering executions. Genuinely unavailable states (gateway
/// disabled, no model available) explain only — no action that
/// cannot work is offered.
struct InFeedCapabilityStateView: View {
    /// Which surface is asking, so the opt-in copy names what that
    /// surface actually sends (§3.2 vs §3.3).
    enum Context {
        case ask
        case caption
    }

    let capability: InFeedCapability?
    var context: Context = .ask
    var onOptIn: (() -> Void)?
    var onOptOut: (() -> Void)?

    /// What this surface sends to the cloud provider, in plain words.
    private var sentDescription: String {
        switch context {
        case .ask:
            return "Your question and the post you are asking about are sent"
        case .caption:
            return "Your draft — the words you have written so far — and the kind of post you are making are sent"
        }
    }

    private var providerSuffix: String {
        capability?.providerId.map { " (\($0))" } ?? ""
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            switch capability?.state {
            case .notBorn:
                Label("Meet your Moliboo first", systemImage: "sparkles")
                    .font(.headline)
                Text("The in-feed assistant is your own Moliboo. Once your Moliboo is born, you can ask it about posts, summarise threads and get help with captions here.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            case .cloudOptInRequired:
                Label("Your Moliboo needs cloud AI for now", systemImage: "cloud")
                    .font(.headline)
                Text("Until your Moliboo can run on your device, it answers using Modula's cloud AI. \(sentDescription) to the cloud provider\(providerSuffix) to generate the answer. Nothing else is sent, and you can turn this off at any time.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if let onOptIn {
                    Button("Use cloud AI", action: onOptIn)
                        .font(.body.weight(.semibold))
                        .accessibilityIdentifier("infeed.optin.enable")
                }
            case .gatewayDisabled, .noModelAvailable, .unknown, .none:
                Label("Your Moliboo cannot answer right now", systemImage: "cloud.slash")
                    .font(.headline)
                Text("The assistant service is not available at the moment. Nothing has been generated — try again later.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            case .ready:
                if capability?.allowRemoteCloud == true, let onOptOut {
                    Label("Cloud AI is on for your Moliboo", systemImage: "cloud")
                        .font(.headline)
                    Text("\(sentDescription) to the cloud provider\(providerSuffix) when you ask. You can turn cloud AI off at any time — your Moliboo will then stop answering until it can run on your device.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Button("Turn off cloud AI", action: onOptOut)
                        .font(.body.weight(.semibold))
                        .accessibilityIdentifier("infeed.optin.disable")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }
}

/// Post detail thread section (§5.1 E2): a Summarise chip when the
/// thread has at least 5 replies, the summary card inline above the
/// replies, and an Ask button opening the conversation sheet.
struct InFeedAssistantSection: View {
    let post: SocialPost

    @Environment(AppEnvironment.self) private var app
    @State private var center = InFeedAssistantCenter.shared
    @State private var summary: InFeedSummary?
    @State private var isSummarising = false
    @State private var failure: InFeedFailure?

    var body: some View {
        Group {
            if center.needsCloudOptIn || center.needsMolibooBirth {
                // §5.3 point 3 / §6.3: in the default opt-in state (and
                // the not-born state) the section explains the state
                // inline and offers the opt-in, instead of rendering
                // nothing and leaving opt-in unreachable.
                VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                    InFeedCapabilityStateView(capability: center.capability, onOptIn: {
                        Task { await optIn() }
                    }, onOptOut: {
                        Task { await optOut() }
                    })
                    if let failure {
                        Text(failure.message)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            } else if center.isAvailable {
                VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                    HStack(spacing: ModulaSpacing.sm) {
                        if post.replyCount >= 5, summary == nil {
                            Button {
                                Task { await summarise() }
                            } label: {
                                Label("Summarise thread", systemImage: "text.alignleft")
                                    .font(.footnote.weight(.semibold))
                            }
                            .buttonStyle(.plain)
                            .disabled(isSummarising)
                            .accessibilityIdentifier("infeed.summarise")
                        }
                        Button {
                            center.ask(post: post)
                        } label: {
                            Label("Ask \(center.molibooName)", systemImage: "sparkles")
                                .font(.footnote.weight(.semibold))
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("infeed.ask")
                        if isSummarising {
                            ProgressView()
                                .accessibilityLabel("\(center.molibooName) is summarising")
                        }
                    }
                    if let summary {
                        summaryCard(summary)
                    }
                    if let failure {
                        Text(failure.message)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    if center.capability?.allowRemoteCloud == true {
                        Button("Turn off cloud AI") { Task { await optOut() } }
                            .font(.footnote.weight(.semibold))
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("infeed.optin.disable")
                    }
                }
                .onAppear {
                    summary = center.cachedSummary(postID: post.id, replyCount: post.replyCount)
                }
            }
        }
    }

    private func summaryCard(_ summary: InFeedSummary) -> some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
            Label("\(center.molibooName)'s summary", systemImage: "sparkles")
                .font(.caption.weight(.bold))
                .foregroundStyle(.secondary)
            if summary.isEmpty {
                Text("There is nothing to summarise yet.")
                    .font(.subheadline)
            } else if summary.text == nil || summary.text?.isEmpty == true {
                Text("Your Moliboo did not return a summary this time. Nothing was generated — try again.")
                    .font(.subheadline)
            } else if let text = summary.text {
                Text(text)
                    .font(.subheadline)
                    .textSelection(.enabled)
                if summary.truncated {
                    Text("Covers the first \(summary.includedReplyCount) of \(summary.replyCount) replies.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Button("Ask about this summary") { center.ask(post: post) }
                .font(.footnote.weight(.semibold))
                .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(ModulaSpacing.sm)
        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("infeed.summary.card")
    }

    private func summarise() async {
        isSummarising = true
        failure = nil
        defer { isSummarising = false }
        do {
            let result = try await InFeedAssistantAPI(client: app.client).summarise(postID: post.id)
            summary = result
            center.storeSummary(result, postID: post.id, replyCount: post.replyCount)
        } catch {
            failure = InFeedFailure(error: error)
        }
    }

    private func optIn() async {
        do {
            try await InFeedAssistantAPI(client: app.client).setAllowRemoteCloud(true)
            await center.refreshCapability(client: app.client)
        } catch {
            failure = InFeedFailure(error: error)
        }
    }

    /// The reversible opt-out (§6.3): sends false, then refreshes the
    /// shared capability at once, so every entry point stops offering
    /// executions and shows the opt-in explanation again.
    private func optOut() async {
        do {
            try await InFeedAssistantAPI(client: app.client).setAllowRemoteCloud(false)
            await center.refreshCapability(client: app.client)
        } catch {
            failure = InFeedFailure(error: error)
        }
    }
}

/// The Ask conversation (§5.2): opens over the feed as a sheet, shows
/// the question, the answer and follow-ups for this session only.
/// Answers arrive as completed gateway executions; while waiting, the
/// UI shows progress — never placeholder text that could be mistaken
/// for an answer.
struct InFeedAskView: View {
    let post: SocialPost

    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var center = InFeedAssistantCenter.shared
    @State private var messages: [(role: String, text: String)] = []
    @State private var draft = ""
    @State private var isSending = false
    @State private var failure: InFeedFailure?
    @State private var conversationId = UUID().uuidString
    @FocusState private var inputFocused: Bool

    private var api: InFeedAssistantAPI { InFeedAssistantAPI(client: app.client) }

    var body: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            header
            if !center.isAvailable {
                InFeedCapabilityStateView(capability: center.capability, onOptIn: {
                    Task { await optIn() }
                }, onOptOut: {
                    Task { await optOut() }
                })
            } else {
                conversation
            }
            Spacer(minLength: 0)
        }
        .padding(ModulaLayout.contentInset)
        .accessibilityIdentifier("infeed.ask.sheet")
    }

    private var header: some View {
        HStack(alignment: .top, spacing: ModulaSpacing.sm) {
            VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
                Text("Ask \(center.molibooName)")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                if let text = post.text, !text.isEmpty {
                    Text(text)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                }
            }
            Spacer()
            Button("Done") { dismiss() }
                .font(.body.weight(.semibold))
                .buttonStyle(.plain)
        }
    }

    private var conversation: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            ScrollView {
                VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                    if messages.isEmpty, !isSending {
                        Text("Ask \(center.molibooName) anything about this post. Answers are based only on the post and its replies — if the answer is not there, \(center.molibooName) will say so.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(Array(messages.enumerated()), id: \.offset) { _, message in
                        VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
                            Text(message.role == "assistant" ? center.molibooName : "You")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.secondary)
                            Text(message.text)
                                .font(.subheadline)
                                .textSelection(.enabled)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    if isSending {
                        HStack(spacing: ModulaSpacing.xs) {
                            ProgressView()
                            Text("\(center.molibooName) is thinking…")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        .accessibilityLabel("\(center.molibooName) is thinking")
                    }
                    if let failure {
                        Text(failure.message)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxHeight: 320)
            HStack(spacing: ModulaSpacing.sm) {
                TextField("Ask about this post", text: $draft, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .focused($inputFocused)
                    .lineLimit(1...4)
                    .accessibilityIdentifier("infeed.ask.input")
                Button("Ask") { Task { await send() } }
                    .font(.body.weight(.semibold))
                    .buttonStyle(.plain)
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSending)
                    .accessibilityIdentifier("infeed.ask.send")
            }
            if center.capability?.allowRemoteCloud == true {
                // §6.3: the opt-in is reversible from the surface
                // itself. Opting out refreshes the capability at
                // once, so this sheet stops offering executions and
                // shows the opt-in explanation again.
                Button("Turn off cloud AI") { Task { await optOut() } }
                    .font(.footnote.weight(.semibold))
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("infeed.optin.disable")
            }
        }
    }

    private func send() async {
        let question = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !isSending else { return }
        draft = ""
        failure = nil
        messages.append((role: "user", text: question))
        isSending = true
        defer { isSending = false }
        do {
            let answer = try await api.ask(
                postID: post.id,
                question: question,
                history: messages.dropLast().map { (role: $0.role, content: $0.text) },
                conversationId: conversationId
            )
            // An empty answer is an honest empty state, never a
            // blank assistant message in the conversation.
            if answer.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                failure = .emptyAnswer
            } else {
                messages.append((role: "assistant", text: answer.text))
            }
        } catch {
            failure = InFeedFailure(error: error)
        }
    }

    private func optIn() async {
        do {
            try await api.setAllowRemoteCloud(true)
            await center.refreshCapability(client: app.client)
        } catch {
            failure = InFeedFailure(error: error)
        }
    }

    private func optOut() async {
        do {
            try await api.setAllowRemoteCloud(false)
            await center.refreshCapability(client: app.client)
        } catch {
            failure = InFeedFailure(error: error)
        }
    }
}

/// Composer caption help (§5.1 E3, §3.3): options render as selectable
/// rows inside the composer flow; tapping one inserts it as editable
/// draft text. The assistant drafts — it never posts.
struct InFeedCaptionView: View {
    let draftText: String
    let mediaKind: String
    let altText: String?
    var onPick: (String) -> Void
    var onHashtag: (String) -> Void

    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var center = InFeedAssistantCenter.shared
    @State private var captions: InFeedCaptions?
    @State private var isLoading = false
    @State private var failure: InFeedFailure?

    var body: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
            HStack {
                Text("Help me write this")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Done") { dismiss() }
                    .font(.body.weight(.semibold))
                    .buttonStyle(.plain)
            }
            if !center.isAvailable {
                // Caption context: the opt-in copy names the draft as
                // what is sent — not a question or a post (§3.3).
                InFeedCapabilityStateView(capability: center.capability, context: .caption, onOptIn: {
                    Task { await optIn() }
                }, onOptOut: {
                    Task { await optOut() }
                })
            } else if isLoading {
                HStack(spacing: ModulaSpacing.xs) {
                    ProgressView()
                    Text("\(center.molibooName) is drafting…")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } else if let captions {
                if captions.options.isEmpty {
                    Text("Your Moliboo did not return any caption drafts this time. Nothing was generated — try again.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Drafts from \(center.molibooName) — tap one to use it, then edit it as yours.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                ForEach(captions.options) { option in
                    Button {
                        onPick(option.text)
                        dismiss()
                    } label: {
                        VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
                            Text(option.tone.capitalized)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.secondary)
                            Text(option.text)
                                .font(.subheadline)
                                .foregroundStyle(.primary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(ModulaSpacing.sm)
                        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("infeed.caption.option")
                }
                if !captions.hashtags.isEmpty {
                    Text("Hashtags")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                    FlowChips(tags: captions.hashtags) { tag in onHashtag(tag) }
                }
            }
            if let failure {
                Text(failure.message)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                Button("Try again") { Task { await load() } }
                    .font(.footnote.weight(.semibold))
                    .buttonStyle(.plain)
            }
            if center.isAvailable, center.capability?.allowRemoteCloud == true {
                // §6.3: reversible here too — opting out refreshes the
                // capability at once and this sheet stops offering
                // caption help until cloud AI is turned on again.
                Button("Turn off cloud AI") { Task { await optOut() } }
                    .font(.footnote.weight(.semibold))
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("infeed.optin.disable")
            }
            Spacer(minLength: 0)
        }
        .padding(ModulaLayout.contentInset)
        .task { await load() }
        .accessibilityIdentifier("infeed.caption.sheet")
    }

    private func load() async {
        guard center.isAvailable, captions == nil, !isLoading else { return }
        isLoading = true
        failure = nil
        defer { isLoading = false }
        do {
            captions = try await InFeedAssistantAPI(client: app.client).captions(
                draftText: draftText,
                mediaKind: mediaKind,
                altText: altText
            )
        } catch {
            failure = InFeedFailure(error: error)
        }
    }

    private func optIn() async {
        do {
            try await InFeedAssistantAPI(client: app.client).setAllowRemoteCloud(true)
            await center.refreshCapability(client: app.client)
            await load()
        } catch {
            failure = InFeedFailure(error: error)
        }
    }

    private func optOut() async {
        do {
            try await InFeedAssistantAPI(client: app.client).setAllowRemoteCloud(false)
            await center.refreshCapability(client: app.client)
        } catch {
            failure = InFeedFailure(error: error)
        }
    }
}

/// Minimal wrapping chip row for hashtag suggestions.
private struct FlowChips: View {
    let tags: [String]
    var onTap: (String) -> Void

    var body: some View {
        HStack(spacing: ModulaSpacing.xs) {
            ForEach(tags, id: \.self) { tag in
                Button("#\(tag)") { onTap(tag) }
                    .font(.footnote.weight(.semibold))
                    .buttonStyle(.plain)
                    .padding(.horizontal, ModulaSpacing.sm)
                    .padding(.vertical, ModulaSpacing.xxs)
                    .background(Color.primary.opacity(0.06), in: Capsule())
            }
        }
    }
}
