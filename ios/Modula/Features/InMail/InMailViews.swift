import SwiftUI

struct InMailRouteView: View {
    let route: InMailRoute

    var body: some View {
        switch route {
        case .inbox: InMailInboxView()
        case .compose: InMailComposer()
        case .thread(let id): InMailThreadView(threadID: id)
        }
    }
}

struct InMailInboxView: View {
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        VStack(spacing: 0) {
            search
            content
        }
        .modulaSoftScrollEdge()
        .navigationTitle("In-Mail")
        .navigationBarTitleDisplayMode(.inline)
        .task { await app.inMail.loadIfNeeded() }
        .modulaRefreshable { await app.inMail.refresh() }
        .accessibilityIdentifier("inmail.inbox")
        .accessibilityValue(RouteSerializer.serialize(.messages(.inMail(.inbox))))
    }

    private var search: some View {
        VStack(alignment: .leading, spacing: 6) {
            ModulaSearchField(text: Bindable(app.inMail).query, prompt: "Search In-Mail")
            if !app.inMail.query.isEmpty, !app.inMail.capabilities.serverSearch {
                Text("Searches loaded threads only.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, ModulaLayout.contentInset)
        .padding(.top, ModulaSpacing.hairline)
        .padding(.bottom, ModulaSpacing.xxs)
    }

    @ViewBuilder
    private var content: some View {
        let items = app.inMail.visibleThreads
        switch app.inMail.loadState {
        case .loading where items.isEmpty:
            MessagesSkeletonList(label: "Loading In-Mail")
        case .failed(let message) where items.isEmpty:
            MessagesFriendlyEmpty(scope: .inMail, retryMessage: message) { await app.inMail.refresh() }
        case _ where items.isEmpty:
            MessagesFriendlyEmpty(scope: .inMail)
        default:
            List(items) { thread in
                Button {
                    app.navigation.push(.messages(.inMail(.thread(thread.id))))
                    HapticEngine.shared.play(.navigation)
                } label: {
                    InMailRow(thread: thread)
                }
                .buttonStyle(.plain)
                .listRowBackground(Color.clear)
                .onAppear {
                    if thread.id == items.last?.id {
                        Task { await app.inMail.loadMore() }
                    }
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    Button {
                        app.navigation.push(.messages(.inMail(.thread(thread.id))))
                    } label: { Label("Open", systemImage: "envelope.open") }
                    .tint(.accentColor)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .modulaSoftScrollEdge()
            .contentMargins(.bottom, CommunicationDock.barClearance, for: .scrollContent)
        }
    }
}

struct InMailRow: View {
    let thread: InMailThread

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                if thread.unread {
                    ModulaUnreadIndicator(count: 1, tone: .accent, maximum: 9).accessibilityHidden(true)
                }
                Text(thread.participants.first?.displayName ?? "In-Mail")
                    .font(.subheadline.weight(thread.unread ? .semibold : .regular))
                Spacer()
                Text(ConversationRow.relative(thread.updatedAt))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text(thread.subject)
                .font(.body.weight(thread.unread ? .semibold : .regular))
                .fixedSize(horizontal: false, vertical: true)
            Text(thread.preview)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([
            thread.unread ? "Unread" : "Read",
            thread.participants.first?.displayName ?? "In-Mail",
            thread.subject,
            thread.preview,
            ConversationRow.relative(thread.updatedAt)
        ].joined(separator: ", "))
        .accessibilityIdentifier("inmail.row.\(thread.id)")
    }
}

struct InMailThreadView: View {
    let threadID: InMailThreadID
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: ModulaSpacing.md) {
                header
                ForEach(app.inMail.messages[threadID] ?? []) { message in
                    article(message)
                    Divider().opacity(0.35)
                }
                reply
            }
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.vertical, ModulaSpacing.md)
            .modulaReadableWidth()
        }
        .modulaSoftScrollEdge()
        .navigationTitle(thread?.subject ?? "In-Mail")
        .navigationBarTitleDisplayMode(.inline)
        .task { await app.inMail.loadThread(threadID) }
        .accessibilityIdentifier("inmail.thread.\(threadID)")
    }

    private var thread: InMailThread? { app.inMail.thread(id: threadID) }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(thread?.subject ?? "In-Mail")
                .font(.title3.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            Text(participantLine)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private var participantLine: String {
        let names = (thread?.participants ?? []).map(\.displayName)
        if names.isEmpty { return "Participants unavailable" }
        return names.joined(separator: ", ")
    }

    private func article(_ message: InMailMessage) -> some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
            HStack {
                Text(message.sender.displayName)
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(ConversationRow.relative(message.createdAt))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text(message.body)
                .font(.body)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(message.sender.displayName), \(ConversationRow.relative(message.createdAt)), \(message.body)")
    }

    private var reply: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
            Text("Reply")
                .font(.headline)
            ModulaComposer(
                text: replyBinding,
                prompt: "Write a reply",
                enabled: app.inMail.capabilities.reply,
                showsAttachmentButton: false,
                onSend: { Task { await app.inMail.reply(to: threadID) } }
            )
            .accessibilityIdentifier("inmail.reply.composer")
        }
    }

    private var replyBinding: Binding<String> {
        Binding(
            get: { app.inMail.replyDrafts[threadID] ?? "" },
            set: { app.inMail.replyDrafts[threadID] = $0 }
        )
    }
}

struct InMailComposer: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        @Bindable var mail = app.inMail
        ScrollView {
            VStack(alignment: .leading, spacing: ModulaSpacing.md) {
                field(title: "To") {
                    TextField("Handle", text: $mail.draft.toHandle)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("inmail.compose.to")
                }
                field(title: "Subject") {
                    TextField("Subject", text: $mail.draft.subject)
                        .accessibilityIdentifier("inmail.compose.subject")
                }
                field(title: "Message") {
                    TextField("Message", text: $mail.draft.body, axis: .vertical)
                        .lineLimit(6...16)
                        .frame(minHeight: dynamicTypeSize.isAccessibilitySize ? 160 : 140, alignment: .topLeading)
                        .accessibilityIdentifier("inmail.compose.body")
                }
                if let error = mail.sendError {
                    Text(error)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
                Button {
                    Task {
                        if let thread = await app.inMail.sendDraft() {
                            app.drafts.discardInMail()
                            app.navigation.replaceTop(with: .messages(.inMail(.thread(thread.id))))
                        }
                    }
                } label: {
                    Text(mail.sendState == .sending ? "Sending…" : "Send")
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: 44)
                }
                .buttonStyle(.modulaPrimary)
                .disabled(mail.sendState == .sending || !mail.capabilities.send)
            }
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.vertical, ModulaSpacing.md)
            .modulaReadableWidth()
        }
        .modulaSoftScrollEdge()
        .navigationTitle("New In-Mail")
        .accessibilityIdentifier("inmail.compose")
        .onChange(of: mail.draft) { _, draft in
            app.drafts.upsertInMail(draft)
        }
        .overlay(alignment: .top) {
            if let error = app.drafts.saveError {
                Text(error)
                    .font(.caption)
                    .padding(10)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: ModulaRadius.control))
            } else if app.drafts.showSavedIndicator {
                Text("Draft saved")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .modulaGlass(in: Capsule(), interactive: false)
                    .padding(.top, ModulaSpacing.xs)
                    .accessibilityLabel("Draft saved")
            }
        }
        .onAppear {
            let resumeID = app.drafts.pendingResumeID.flatMap { id in app.drafts.inMailDraft(id: id) != nil ? id : nil }
            app.drafts.pendingResumeID = resumeID == nil ? app.drafts.pendingResumeID : nil
            if let persisted = app.drafts.inMailDraft(id: resumeID ?? "inmail-primary"),
               mail.draft.toHandle.isEmpty,
               mail.draft.subject.isEmpty,
               mail.draft.body.isEmpty {
                mail.draft = persisted.asComposerDraft()
            }
        }
        .accessibilityValue(RouteSerializer.serialize(.messages(.inMail(.compose))))
    }

    private func field<Content: View>(title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            content()
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .frame(minHeight: 44, alignment: .leading)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: ModulaRadius.control, style: .continuous))
        }
    }
}
