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
// GET /v1/ai/in-feed/capability and entry points render only when the
// server says the assistant can really answer. When it cannot, the
// surfaces show the honest reason — cloud opt-in (§6.3, default off),
// no Moliboo born yet, quota used up, or the gateway unavailable —
// never a canned or sample answer.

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

/// The honest not-ready states (§5.3, §6.3): explains why the assistant
/// cannot answer and, for the cloud opt-in, offers the one-tap enable
/// naming what will be sent. Turning the opt-in off again is in the
/// same words — the entry points simply disappear.
struct InFeedCapabilityStateView: View {
    let capability: InFeedCapability?
    var onOptIn: (() -> Void)?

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
                Text("Until your Moliboo can run on your device, it answers using Modula's cloud AI. Your question and the post you are asking about are sent to the cloud provider\(capability?.providerId.map { " (\($0))" } ?? "") to generate the answer. Nothing else is sent, and you can turn this off at any time.")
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
                EmptyView()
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
            if center.isAvailable {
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
                InFeedCapabilityStateView(capability: center.capability) {
                    Task { await optIn() }
                }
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
            messages.append((role: "assistant", text: answer.text))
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
                InFeedCapabilityStateView(capability: center.capability) {
                    Task { await optIn() }
                }
            } else if isLoading {
                HStack(spacing: ModulaSpacing.xs) {
                    ProgressView()
                    Text("\(center.molibooName) is drafting…")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } else if let captions {
                Text("Drafts from \(center.molibooName) — tap one to use it, then edit it as yours.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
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
