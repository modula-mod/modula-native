import SwiftUI

/// The Thought bubble on a personal identity: one short-lived
/// thought anchored to the identity picture, separate from Focus.
///
/// Invisible until proven: nothing renders, not even an add button,
/// until `GET /v1/thoughts/capabilities` succeeds AND the thought
/// read for this identity succeeds. The server domain is draft PR
/// #559 in modula-mod/modula-latest, PR-only while server merging is
/// held, so on every server today the capabilities route does not
/// exist and this view is empty. A failed thought read also stays
/// invisible, because offering "add" over a thought we could not
/// load could replace it unseen. There is no music UI: capabilities
/// disable music and the contract has no music field.
///
/// Expired is absent. The server omits expired, deleted and
/// invisible thoughts, and a thought loaded while live removes
/// itself here at its expiry instead of lingering on screen.

private enum ThoughtSheetMode: String, Identifiable {
    case detail, composer
    var id: String { rawValue }
}

struct ThoughtIdentityBubble: View {
    /// The identity's actor id from the profile DTO; nil for a
    /// stranger means there is nothing honest to ask the server for.
    let actorID: String?
    /// The signed-in person's own primary identity only. Acting,
    /// owned and page identities are read as other people, because
    /// the server takes the thought owner from the session alone.
    let isOwn: Bool

    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var capabilities: ThoughtCapabilities?
    @State private var thought: ThoughtDto?
    @State private var sheet: ThoughtSheetMode?

    private var loadKey: String {
        "\(app.auth.account?.accountId ?? "signed-out")|\(actorID ?? "")|\(isOwn)"
    }

    var body: some View {
        Group {
            if let capabilities {
                if let thought, thought.isLive() {
                    Button {
                        sheet = .detail
                    } label: {
                        ThoughtBubbleContent(thought: thought)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(ThoughtCopy.accessibilityLabel(for: thought))
                    .accessibilityHint(isOwn ? "Open your thought" : "Open this thought")
                    .accessibilityIdentifier("thought.bubble")
                    .transition(.opacity)
                } else if isOwn {
                    Button {
                        sheet = .composer
                    } label: {
                        Label("Add a thought", systemImage: "text.bubble")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .frame(minHeight: 36)
                            .background(.regularMaterial, in: Capsule())
                            .shadow(color: .black.opacity(0.14), radius: 6, y: 2)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("thought.add")
                    .transition(.opacity)
                }
                // Keep the sheet anchored to the loaded capabilities
                // even while the bubble itself is empty.
                Color.clear
                    .frame(width: 0, height: 0)
                    .accessibilityHidden(true)
                    .sheet(item: $sheet) { mode in
                        Group {
                            ModulaSheet(sizing: .form) {
                                sheetContent(mode, capabilities: capabilities)
                            }
                        }
                        .modulaSheetStyle()
                    }
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: thought?.thoughtId)
        .task(id: loadKey) { await load() }
        .task(id: thought?.thoughtId) { await removeAtExpiry() }
    }

    @ViewBuilder
    private func sheetContent(_ mode: ThoughtSheetMode, capabilities: ThoughtCapabilities) -> some View {
        switch mode {
        case .detail:
            if let thought {
                ThoughtDetailView(
                    capabilities: capabilities,
                    thought: thought,
                    onEdit: { sheet = .composer },
                    onChanged: { self.thought = $0 },
                    onDeleted: { self.thought = nil }
                )
            }
        case .composer:
            ThoughtComposerView(capabilities: capabilities, existing: thought) { saved in
                thought = saved
            }
        }
    }

    private func load() async {
        capabilities = nil
        thought = nil
        sheet = nil
        do {
            let loaded = try await app.client.thoughtCapabilities()
            let current: ThoughtDto?
            if isOwn {
                guard app.auth.isSignedIn else { return }
                current = try await app.client.myThought()
            } else {
                guard let actorID, !actorID.isEmpty else { return }
                current = try await app.client.thoughts(actorIds: [actorID]).first
            }
            guard !Task.isCancelled else { return }
            thought = current
            capabilities = loaded
        } catch {
            // Fail closed on every failure: no route, no session, a
            // shape this build does not recognise, or a server error
            // all leave the identity exactly as it was.
            capabilities = nil
            thought = nil
        }
    }

    private func removeAtExpiry() async {
        guard let current = thought, let expiry = current.expiryDate else { return }
        let interval = expiry.timeIntervalSinceNow
        if interval <= 0 {
            thought = nil
            sheet = nil
            return
        }
        try? await Task.sleep(for: .seconds(interval))
        guard !Task.isCancelled, thought?.thoughtId == current.thoughtId else { return }
        thought = nil
        sheet = nil
    }
}

// MARK: - Copy and bubble

enum ThoughtCopy {
    static func feelingLine(_ thought: ThoughtDto) -> String? {
        thought.feelingId.map { "Feeling \(ThoughtFeelingLabel.title(for: $0).lowercased())" }
    }

    static func accessibilityLabel(for thought: ThoughtDto) -> String {
        var parts = [thought.isOwner ? "Your thought" : "\(thought.owner.displayName)’s thought"]
        if let text = thought.text { parts.append(text) }
        if let feeling = feelingLine(thought) { parts.append(feeling) }
        if !thought.emojis.isEmpty { parts.append(thought.emojis.joined(separator: " ")) }
        if thought.gif != nil { parts.append("GIF") }
        if let expiry = thought.expiryDate {
            parts.append("Expires \(expiry.formatted(.relative(presentation: .named)))")
        }
        return parts.joined(separator: ". ")
    }
}

private struct ThoughtBubbleContent: View {
    let thought: ThoughtDto

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let gif = thought.gif, let url = gif.displayURL {
                AsyncImage(url: url) { image in
                    image.resizable().scaledToFill()
                } placeholder: {
                    Color.secondary.opacity(0.15)
                }
                .frame(width: 84, height: 60)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .accessibilityHidden(true)
            }
            if let text = thought.text {
                Text(text)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
            }
            if let feeling = ThoughtCopy.feelingLine(thought) {
                Text(feeling)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if !thought.emojis.isEmpty {
                Text(thought.emojis.joined(separator: " "))
                    .font(.subheadline)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .frame(maxWidth: 196, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: .black.opacity(0.16), radius: 8, y: 3)
        // The thought tail: two shrinking circles falling towards the
        // identity picture the bubble is anchored to.
        .overlay(alignment: .bottomLeading) {
            Circle()
                .fill(.regularMaterial)
                .frame(width: 12, height: 12)
                .offset(x: 18, y: 9)
                .accessibilityHidden(true)
        }
        .overlay(alignment: .bottomLeading) {
            Circle()
                .fill(.regularMaterial)
                .frame(width: 7, height: 7)
                .offset(x: 12, y: 19)
                .accessibilityHidden(true)
        }
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

// MARK: - Detail, reactions and replies

private struct ThoughtDetailView: View {
    let capabilities: ThoughtCapabilities
    @State var thought: ThoughtDto
    let onEdit: () -> Void
    let onChanged: (ThoughtDto) -> Void
    let onDeleted: () -> Void

    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var reactions: ThoughtReactions?
    @State private var reactionsFailed = false
    @State private var replyText = ""
    @State private var replyKey = ""
    @State private var replyKeyText = ""
    @State private var busy = false
    @State private var errorMessage: String?
    @State private var notice: String?
    @State private var confirmsDelete = false

    private static let reactionChoices = ["❤️", "😂", "😮", "😢", "👏", "🔥"]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    content
                    if capabilities.reactionsEnabled {
                        if thought.isOwner {
                            ownerReactions
                        } else if app.auth.isSignedIn {
                            reactionPicker
                        }
                    }
                    if capabilities.repliesEnabled, !thought.isOwner, app.auth.isSignedIn {
                        replyComposer
                    }
                    if thought.isOwner {
                        ownerActions
                    }
                    if let notice {
                        Text(notice).font(.subheadline).foregroundStyle(.secondary)
                    }
                    if let errorMessage {
                        Text(errorMessage)
                            .font(.subheadline)
                            .foregroundStyle(.red)
                            .accessibilityIdentifier("thought.detail.error")
                    }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .navigationTitle(thought.isOwner ? "Your thought" : "Thought")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                }
            }
            .confirmationDialog(
                "Delete this thought?",
                isPresented: $confirmsDelete,
                titleVisibility: .visible
            ) {
                Button("Delete thought", role: .destructive) {
                    Task { await deleteThought() }
                }
                Button("Keep it", role: .cancel) {}
            } message: {
                Text("It will disappear from your identity straight away. Replies already sent stay in chat, without the thought itself.")
            }
            .task(id: thought.thoughtId) { await loadReactions() }
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let gif = thought.gif, let url = gif.displayURL {
                AsyncImage(url: url) { image in
                    image.resizable().scaledToFit()
                } placeholder: {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 140)
                }
                .frame(maxWidth: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .accessibilityLabel(gif.title.map { "GIF: \($0)" } ?? "GIF")
            }
            if let text = thought.text {
                Text(text).font(.title3.weight(.medium))
            }
            if let feeling = ThoughtCopy.feelingLine(thought) {
                Text(feeling).font(.subheadline).foregroundStyle(.secondary)
            }
            if !thought.emojis.isEmpty {
                Text(thought.emojis.joined(separator: " ")).font(.title3)
            }
            if let expiry = thought.expiryDate {
                Label("Expires \(expiry.formatted(.relative(presentation: .named)))", systemImage: "clock")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            // Audience is the owner's business; the DTO carries it,
            // but a viewer is never told which list let them in.
            if thought.isOwner {
                Label(thought.audience.title, systemImage: thought.audience.symbol)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var reactionPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("React").font(.headline)
            HStack(spacing: 8) {
                ForEach(Self.reactionChoices, id: \.self) { emoji in
                    let selected = thought.viewerReaction == emoji
                    Button {
                        Task { await toggleReaction(emoji) }
                    } label: {
                        Text(emoji)
                            .font(.title3)
                            .frame(width: 44, height: 44)
                            .background(
                                selected ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.08),
                                in: Circle()
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(busy)
                    .accessibilityLabel(selected ? "Remove your \(emoji) reaction" : "React with \(emoji)")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
    }

    @ViewBuilder
    private var ownerReactions: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Reactions").font(.headline)
            if reactionsFailed {
                Text("Reactions couldn’t be loaded just now.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else if let reactions {
                if reactions.items.isEmpty {
                    Text("No reactions yet.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                } else {
                    if !reactions.summary.isEmpty {
                        Text(reactions.summary.map { "\($0.emoji) \($0.count)" }.joined(separator: "   "))
                            .font(.subheadline)
                    }
                    ForEach(reactions.items) { reaction in
                        HStack(spacing: 10) {
                            Text(reaction.emoji)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(reaction.displayName).font(.subheadline.weight(.medium))
                                Text("@\(reaction.handle)").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            } else {
                ProgressView()
            }
        }
    }

    private var replyComposer: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Reply").font(.headline)
            Text("Your reply is sent as a direct message.")
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField("Write a reply", text: $replyText, axis: .vertical)
                .lineLimit(2...5)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("thought.reply.text")
            Button {
                Task { await sendReply() }
            } label: {
                if busy {
                    ProgressView()
                } else {
                    Text("Send reply").font(.subheadline.weight(.semibold))
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(busy || replyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityIdentifier("thought.reply.send")
        }
    }

    private var ownerActions: some View {
        HStack(spacing: 12) {
            Button {
                onEdit()
            } label: {
                Label("Edit", systemImage: "pencil")
            }
            .buttonStyle(.borderedProminent)
            .disabled(busy)
            .accessibilityIdentifier("thought.edit")

            Button(role: .destructive) {
                confirmsDelete = true
            } label: {
                Label("Delete", systemImage: "trash")
            }
            .buttonStyle(.bordered)
            .disabled(busy)
            .accessibilityIdentifier("thought.delete")
        }
    }

    private func loadReactions() async {
        guard capabilities.reactionsEnabled, thought.isOwner else { return }
        do {
            reactions = try await app.client.thoughtReactions(thoughtId: thought.thoughtId)
            reactionsFailed = false
        } catch {
            reactions = nil
            reactionsFailed = true
        }
    }

    private func toggleReaction(_ emoji: String) async {
        guard !busy else { return }
        busy = true
        errorMessage = nil
        defer { busy = false }
        do {
            if thought.viewerReaction == emoji {
                try await app.client.removeThoughtReaction(thoughtId: thought.thoughtId)
                thought.viewerReaction = nil
            } else {
                try await app.client.reactToThought(thoughtId: thought.thoughtId, emoji: emoji)
                thought.viewerReaction = emoji
            }
            onChanged(thought)
        } catch {
            errorMessage = ThoughtErrorCopy.message(for: error)
        }
    }

    private func sendReply() async {
        let text = replyText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !busy, !text.isEmpty else { return }
        // One key per reply intent: a retry of the same text reuses
        // it, so the message can never land twice; edited text is a
        // new intent and gets a new key.
        if replyKey.isEmpty || replyKeyText != text {
            replyKey = "thought-reply-\(UUID().uuidString)"
            replyKeyText = text
        }
        busy = true
        errorMessage = nil
        notice = nil
        defer { busy = false }
        do {
            _ = try await app.client.replyToThought(
                thoughtId: thought.thoughtId, text: text, idempotencyKey: replyKey
            )
            replyText = ""
            replyKey = ""
            replyKeyText = ""
            notice = "Reply sent."
        } catch {
            errorMessage = ThoughtErrorCopy.message(for: error)
        }
    }

    private func deleteThought() async {
        guard !busy else { return }
        busy = true
        errorMessage = nil
        defer { busy = false }
        do {
            try await app.client.deleteThought()
            onDeleted()
            dismiss()
        } catch {
            errorMessage = ThoughtErrorCopy.message(for: error)
        }
    }
}

// MARK: - Composer

private struct ThoughtComposerView: View {
    let capabilities: ThoughtCapabilities
    let existing: ThoughtDto?
    let onSaved: (ThoughtDto) -> Void

    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var feelingId: String?
    @State private var emojiText: String
    @State private var gif: ThoughtGifDto?
    /// Nil until the person chooses. A new thought has no default
    /// audience, so nothing can be published wider than intended by
    /// forgetting a picker; an edit starts from the real audience.
    @State private var audience: ThoughtAudience?
    @State private var durationSeconds: Int?
    @State private var showsGifPicker = false
    @State private var busy = false
    @State private var errorMessage: String?

    init(capabilities: ThoughtCapabilities, existing: ThoughtDto?, onSaved: @escaping (ThoughtDto) -> Void) {
        self.capabilities = capabilities
        self.existing = existing
        self.onSaved = onSaved
        _text = State(initialValue: existing?.text ?? "")
        _feelingId = State(initialValue: existing?.feelingId)
        _emojiText = State(initialValue: (existing?.emojis ?? []).joined())
        _gif = State(initialValue: existing?.gif)
        _audience = State(initialValue: existing?.audience)
        // Editing keeps the current expiry unless a duration is
        // chosen; a new thought starts at the server default.
        _durationSeconds = State(initialValue: existing == nil ? capabilities.defaultDurationSeconds : nil)
    }

    private var trimmedText: String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Swift Characters are extended grapheme clusters, the same unit
    /// the server counts. Over the cap is refused here and on the
    /// server, never silently cut.
    private var textTooLong: Bool { trimmedText.count > capabilities.textMaxGraphemes }

    private var emojis: [String] {
        emojiText.filter { !$0.isWhitespace }.map { String($0) }
    }

    private var emojisValid: Bool {
        emojis.count <= capabilities.emojiMax && Set(emojis).count == emojis.count
    }

    private var hasContent: Bool {
        !trimmedText.isEmpty || feelingId != nil || !emojis.isEmpty || (capabilities.gifEnabled && gif != nil)
    }

    private var canSave: Bool {
        !busy && hasContent && !textTooLong && emojisValid && audience != nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Thought") {
                    TextField("What are you thinking?", text: $text, axis: .vertical)
                        .lineLimit(2...4)
                        .accessibilityIdentifier("thought.composer.text")
                    HStack {
                        if textTooLong {
                            Text("Too long — a thought is at most \(capabilities.textMaxGraphemes) characters. Nothing has been cut.")
                                .foregroundStyle(.red)
                        }
                        Spacer()
                        Text("\(trimmedText.count) of \(capabilities.textMaxGraphemes)")
                            .foregroundStyle(textTooLong ? Color.red : Color.secondary)
                            .monospacedDigit()
                    }
                    .font(.caption)
                }

                Section("Feeling") {
                    Picker("Feeling", selection: $feelingId) {
                        Text("None").tag(nil as String?)
                        ForEach(capabilities.feelingIds, id: \.self) { id in
                            Text(ThoughtFeelingLabel.title(for: id)).tag(id as String?)
                        }
                    }
                    .accessibilityIdentifier("thought.composer.feeling")
                }

                if capabilities.emojiMax > 0 {
                    Section {
                        TextField("Emoji", text: $emojiText)
                            .autocorrectionDisabled()
                            .accessibilityIdentifier("thought.composer.emoji")
                        if !emojisValid {
                            Text("Up to \(capabilities.emojiMax) different emoji.")
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                    } header: {
                        Text("Emoji")
                    } footer: {
                        Text("Up to \(capabilities.emojiMax), each one different.")
                    }
                }

                // Only when the server says its GIF pipeline is
                // configured, and only through that same picker.
                if capabilities.gifEnabled {
                    Section("GIF") {
                        if let gif, let url = gif.displayURL {
                            AsyncImage(url: url) { image in
                                image.resizable().scaledToFit()
                            } placeholder: {
                                ProgressView().frame(maxWidth: .infinity, minHeight: 120)
                            }
                            .frame(maxWidth: .infinity, maxHeight: 220)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .accessibilityLabel(gif.title.map { "GIF: \($0)" } ?? "GIF")
                            Button("Remove GIF", role: .destructive) { self.gif = nil }
                        } else {
                            Button {
                                showsGifPicker = true
                            } label: {
                                Label("Choose a GIF", systemImage: "play.square.stack")
                            }
                            .accessibilityIdentifier("thought.composer.gif")
                        }
                    }
                }

                Section {
                    ForEach(capabilities.audiences) { option in
                        Button {
                            audience = option
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: option.symbol)
                                    .frame(width: 24)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(option.title).foregroundStyle(.primary)
                                    Text(option.detail).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if audience == option {
                                    Image(systemName: "checkmark")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(audience == option ? .isSelected : [])
                        .accessibilityIdentifier("thought.composer.audience.\(option.rawValue)")
                    }
                } header: {
                    Text("Who can see it?")
                } footer: {
                    if audience == nil {
                        Text("Choose who can see this thought before saving. There is no default.")
                    }
                }

                Section("Lasts for") {
                    Picker("Lasts for", selection: $durationSeconds) {
                        if existing != nil {
                            Text("Keep current expiry").tag(nil as Int?)
                        }
                        ForEach(capabilities.durationsSeconds, id: \.self) { seconds in
                            Text(ThoughtDurationLabel.title(seconds: seconds)).tag(seconds as Int?)
                        }
                    }
                    .accessibilityIdentifier("thought.composer.duration")
                    if existing != nil, durationSeconds != nil {
                        Text("Choosing a length starts the clock again from now.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if let errorMessage {
                    Section {
                        Text(errorMessage)
                            .foregroundStyle(.red)
                            .accessibilityIdentifier("thought.composer.error")
                    }
                }
            }
            .navigationTitle(existing == nil ? "Add a thought" : "Edit thought")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(busy)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button {
                        Task { await save() }
                    } label: {
                        if busy {
                            ProgressView()
                        } else {
                            Text("Save").fontWeight(.semibold)
                        }
                    }
                    .disabled(!canSave)
                    .accessibilityIdentifier("thought.composer.save")
                }
            }
            .sheet(isPresented: $showsGifPicker) {
                Group {
                    ModulaSheet(sizing: .full) {
                        NavigationStack {
                            ModulaGifPicker(
                                repository: GreenfieldGifRepository(client: app.client),
                                onPick: { picked in
                                    gif = ThoughtGifDto(
                                        id: picked.id,
                                        url: picked.url.absoluteString,
                                        previewUrl: picked.previewURL.absoluteString,
                                        width: picked.width,
                                        height: picked.height,
                                        title: picked.title
                                    )
                                    showsGifPicker = false
                                }
                            )
                            .navigationTitle("Choose a GIF")
                            .navigationBarTitleDisplayMode(.inline)
                            .toolbar {
                                ToolbarItem(placement: .cancellationAction) {
                                    Button("Cancel") { showsGifPicker = false }
                                }
                            }
                        }
                    }
                }
                .modulaSheetStyle()
            }
        }
    }

    private func save() async {
        guard canSave, let audience else { return }
        let input = ThoughtWriteInput(
            text: trimmedText.isEmpty ? nil : trimmedText,
            feelingId: feelingId,
            emojis: emojis,
            // A GIF is only sent while the capability is on; if the
            // server switched its pipeline off, an edit clears it
            // rather than resending something it will refuse.
            gif: capabilities.gifEnabled ? gif : nil,
            audience: audience,
            durationSeconds: durationSeconds
        )
        busy = true
        errorMessage = nil
        defer { busy = false }
        do {
            let saved: ThoughtDto
            if let existing {
                saved = try await app.client.patchThought(
                    thoughtId: existing.thoughtId,
                    expectedVersion: existing.version,
                    input: input
                )
            } else {
                saved = try await app.client.putThought(input)
            }
            onSaved(saved)
            dismiss()
        } catch {
            errorMessage = ThoughtErrorCopy.message(for: error)
        }
    }
}
