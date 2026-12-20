import AVFoundation
import CryptoKit
import Speech
import SwiftUI

// MARK: - Who reacted (16)

struct MessageReactorsSheet: View {
    let message: Message
    var onToggle: (String) -> Void
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if let rows = app.messaging.reactionDetails[message.id], !rows.isEmpty {
                    ForEach(rows) { row in
                        Section {
                            ForEach(row.actors) { person in
                                HStack(spacing: ModulaSpacing.sm) {
                                    ModulaAvatar(initials: person.initials, url: person.avatarURL, size: 36)
                                    VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                                        Text(person.displayName).font(.body.weight(.medium))
                                        if !person.handle.isEmpty { Text("@\(person.handle)").font(.caption).foregroundStyle(.secondary) }
                                    }
                                }
                            }
                        } header: {
                            HStack {
                                Text(row.emoji)
                                Text(row.count == 1 ? "1 person" : "\(row.count) people")
                                Spacer()
                                if app.messaging.capabilities.reactions {
                                    Button(row.mine ? "Remove" : "Add") { onToggle(row.emoji) }
                                        .font(.caption.weight(.semibold))
                                }
                            }
                        }
                    }
                } else {
                    ContentUnavailableView("No names yet", systemImage: "face.smiling", description: Text("We couldn't load who sent these reactions."))
                }
            }
            .navigationTitle("Reactions")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        .task { await app.messaging.loadReactionDetails(message) }
        .accessibilityIdentifier("messages.reactors")
    }
}

// MARK: - Seen by (30)

struct MessageReceiptsSheet: View {
    let message: Message
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if let receipts = app.messaging.receiptsByMessage[message.id] {
                    if receipts.receiptsDisabled {
                        Text("Read receipts are off, so this list isn't available.")
                            .foregroundStyle(.secondary)
                    } else {
                        if !receipts.readBy.isEmpty {
                            Section("Seen") {
                                ForEach(receipts.readBy) { row in
                                    HStack(spacing: 10) {
                                        ModulaAvatar(initials: row.participant.initials, url: row.participant.avatarURL, size: 28,
                                                     name: row.participant.displayName)
                                        Text(row.participant.displayName)
                                        Spacer()
                                        if let readAt = row.readAt {
                                            Text(MessageTimeline.label(for: readAt)).font(.caption).foregroundStyle(.secondary)
                                        }
                                    }
                                }
                            }
                        }
                        if !receipts.notYet.isEmpty {
                            Section("Not yet") {
                                ForEach(receipts.notYet) { person in
                                    Text(person.displayName)
                                }
                            }
                        }
                        if receipts.hiddenCount > 0 {
                            Text("\(receipts.hiddenCount) hidden because of privacy or blocks.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                } else {
                    ProgressView()
                }
            }
            .navigationTitle("Seen by")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        .task { await app.messaging.loadReceipts(message) }
        .accessibilityIdentifier("messages.receipts")
    }
}

// MARK: - Voice note playback (19)

@MainActor
private final class MessageAudioPlayer: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published var isPlaying = false
    @Published var progress: CGFloat = 0
    @Published var loading = false
    @Published var rate: Float = 1
    private var player: AVAudioPlayer?
    private var timer: Timer?

    func toggle(url: URL, client: GreenfieldClient) async {
        if let player {
            if player.isPlaying { pause() } else { play(player) }
            return
        }
        guard let player = await prepare(url: url, client: client) else { return }
        play(player)
    }

    /// Scrubbing: seeks (loading first if needed) without starting playback.
    func seek(to fraction: CGFloat, url: URL, client: GreenfieldClient) async {
        let clamped = min(1, max(0, fraction))
        progress = clamped
        guard let player = await prepare(url: url, client: client), player.duration > 0 else { return }
        player.currentTime = player.duration * Double(clamped)
    }

    func cycleRate() {
        rate = rate == 1 ? 1.5 : (rate == 1.5 ? 2 : 1)
        player?.rate = rate
    }

    private func prepare(url: URL, client: GreenfieldClient) async -> AVAudioPlayer? {
        if let player { return player }
        loading = true
        defer { loading = false }
        guard let data = await MessageVoiceData.load(url: url, client: client),
              let player = try? AVAudioPlayer(data: data) else { return nil }
        player.delegate = self
        player.enableRate = true
        player.rate = rate
        player.prepareToPlay()
        self.player = player
        return player
    }

    private func play(_ player: AVAudioPlayer) {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio)
        try? AVAudioSession.sharedInstance().setActive(true)
        player.rate = rate
        player.play()
        isPlaying = true
        startTimer()
    }

    private func pause() {
        player?.pause()
        isPlaying = false
        timer?.invalidate()
    }

    private func startTimer() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] timer in
            // The owner is gone (sheet/row dismissed mid-recording or playback): stop the run-loop timer too.
            guard self != nil else { timer.invalidate(); return }
            Task { @MainActor in
                guard let self, let player = self.player, player.duration > 0 else { return }
                self.progress = CGFloat(player.currentTime / player.duration)
            }
        }
    }

    nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        Task { @MainActor in
            self.isPlaying = false
            self.progress = 0
            self.timer?.invalidate()
        }
    }
}

/// Voice-note bytes (file or authenticated media URL), shared by playback and transcription.
enum MessageVoiceData {
    static func load(url: URL, client: GreenfieldClient) async -> Data? {
        if url.isFileURL { return try? Data(contentsOf: url) }
        return try? await client.mediaData(from: url, maximumBytes: 20_000_000)
    }
}

/// Voice transcripts. No server transcription capability exists, so this is on-device only
/// (SFSpeechRecognizer with `requiresOnDeviceRecognition`; audio never leaves the phone).
/// Permission is asked the first time someone opens a transcript. Results are cached on disk
/// under a hash of the attachment id with complete file protection (find 76) — the cache is
/// the words of a private voice note, so it is never plaintext-named, never indexed, never
/// sent anywhere, and the in-memory copy dies with the account like the directory does.
@MainActor @Observable
final class MessageVoiceTranscripts {
    static let shared = MessageVoiceTranscripts()

    enum Phase: Equatable { case idle, working, done(String), failed(String) }

    private(set) var phases: [String: Phase] = [:]
    /// Attachments whose transcript is expanded under the bubble.
    var expanded: Set<String> = []
    /// Bumped on account change: a recognition still running for the previous
    /// identity can neither show nor re-cache its result after the purge.
    private var generation = 0

    func resetForAccountChange() {
        generation += 1
        phases = [:]
        expanded = []
    }

    /// Delete this transcript from memory and disk; the voice note itself is untouched.
    func remove(_ id: String) {
        if let url = Self.fileURL(id) { try? FileManager.default.removeItem(at: url) }
        if let legacy = Self.legacyFileURL(id) { try? FileManager.default.removeItem(at: legacy) }
        phases[id] = nil
        expanded.remove(id)
    }

    func phase(_ id: String) -> Phase {
        if let phase = phases[id] { return phase }
        if let cached = Self.cached(id) { return .done(cached) }
        return .idle
    }

    func show(_ attachment: MessageAttachment, client: GreenfieldClient) {
        expanded.insert(attachment.id)
        transcribe(attachment, client: client)
    }

    func toggle(_ attachment: MessageAttachment, client: GreenfieldClient) {
        if expanded.contains(attachment.id) { expanded.remove(attachment.id) } else { show(attachment, client: client) }
    }

    func transcribe(_ attachment: MessageAttachment, client: GreenfieldClient) {
        let id = attachment.id
        switch phase(id) {
        case .working, .done: return
        case .idle, .failed: break
        }
        guard let url = attachment.url else { phases[id] = .failed("This voice note isn't available."); return }
        phases[id] = .working
        let startedGeneration = generation
        Task {
            let result = await Self.recognize(url: url, client: client)
            guard startedGeneration == generation else { return }
            switch result {
            case .success(let text):
                phases[id] = .done(text)
                Self.store(text, id: id)
            case .failure(let message):
                phases[id] = .failed(message.text)
            }
        }
    }

    struct Failure: Error { let text: String }

    private static func recognize(url: URL, client: GreenfieldClient) async -> Result<String, Failure> {
        let status: SFSpeechRecognizerAuthorizationStatus = SFSpeechRecognizer.authorizationStatus() == .notDetermined
            ? await withCheckedContinuation { cont in SFSpeechRecognizer.requestAuthorization { cont.resume(returning: $0) } }
            : SFSpeechRecognizer.authorizationStatus()
        guard status == .authorized else { return .failure(Failure(text: "Allow Speech Recognition in Settings to see transcripts.")) }
        // Current locale only, and only when it truly works on-device: no
        // silent fall-through to another language guessing at the words.
        guard let recognizer = SFSpeechRecognizer(locale: Locale.current),
              recognizer.isAvailable, recognizer.supportsOnDeviceRecognition else {
            return .failure(Failure(text: "On-device transcription isn't available for this language."))
        }
        guard let data = await MessageVoiceData.load(url: url, client: client) else {
            return .failure(Failure(text: "Couldn't load this voice note."))
        }
        let candidate = url.pathExtension.lowercased()
        let ext = ["m4a", "caf", "wav", "mp3", "aac"].contains(candidate) ? candidate : "m4a"
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("voice-\(UUID().uuidString).\(ext)")
        // Decrypted audio, briefly: complete protection, deleted on the way out.
        guard (try? data.write(to: file, options: [.completeFileProtection])) != nil else { return .failure(Failure(text: "Couldn't read this voice note.")) }
        defer { try? FileManager.default.removeItem(at: file) }
        let request = SFSpeechURLRecognitionRequest(url: file)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        request.addsPunctuation = true
        let once = TranscriptOnce()
        return await withCheckedContinuation { cont in
            _ = recognizer.recognitionTask(with: request) { result, error in
                if let result, result.isFinal {
                    guard once.claim() else { return }
                    let text = result.bestTranscription.formattedString
                    cont.resume(returning: text.isEmpty ? .failure(Failure(text: "No speech found.")) : .success(text))
                } else if error != nil {
                    guard once.claim() else { return }
                    cont.resume(returning: .failure(Failure(text: "No speech found.")))
                }
            }
        }
    }

    private final class TranscriptOnce: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false
        func claim() -> Bool { lock.withLock { if done { return false }; done = true; return true } }
    }

    /// The attachment id never appears in the filename (find 76).
    nonisolated static func cacheFileName(_ id: String) -> String {
        SHA256.hash(data: Data(id.utf8)).map { String(format: "%02x", $0) }.joined() + ".txt"
    }

    private static func folder() -> URL? {
        guard let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first else { return nil }
        let folder = base.appendingPathComponent("VoiceTranscripts", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private static func fileURL(_ id: String) -> URL? { folder()?.appendingPathComponent(cacheFileName(id)) }

    /// Pre-find-76 name: the raw id, unprotected. Read once, rewritten hashed
    /// and protected, then deleted — never left sitting beside the new copy.
    private static func legacyFileURL(_ id: String) -> URL? {
        folder()?.appendingPathComponent(id.replacingOccurrences(of: "/", with: "_") + ".txt")
    }

    private static func cached(_ id: String) -> String? {
        if let url = fileURL(id), let text = try? String(contentsOf: url, encoding: .utf8) { return text }
        guard let legacy = legacyFileURL(id), let text = try? String(contentsOf: legacy, encoding: .utf8) else { return nil }
        store(text, id: id)
        try? FileManager.default.removeItem(at: legacy)
        return text
    }

    private static func store(_ text: String, id: String) {
        guard let url = fileURL(id) else { return }
        try? Data(text.utf8).write(to: url, options: [.atomic, .completeFileProtection])
    }
}

/// Compact voice bubble: play · scrubbable neutral waveform · time · speed, with a small
/// "Transcript" control that expands the on-device transcript underneath.
struct MessageVoicePlayer: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let attachment: MessageAttachment
    var accent: Color
    /// Glyph on the play circle (the inverse of `accent`).
    var glyph: Color = .modulaOnPrimary
    /// Someone else's note: shows the unplayed dot until you play it (Round 17).
    var incoming: Bool = false
    @StateObject private var player = MessageAudioPlayer()
    @Environment(AppEnvironment.self) private var app
    private var transcripts: MessageVoiceTranscripts { .shared }

    var body: some View {
        let duration = attachment.durationMs ?? 0
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: ModulaSpacing.xs) {
                Button {
                    guard let url = attachment.url else { return }
                    if incoming {
                        withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) { MessageVoicePlayedStore.shared.markPlayed(attachment.id) }
                    }
                    Task { await player.toggle(url: url, client: app.client) }
                } label: {
                    Group {
                        if player.loading { ProgressView().controlSize(.small).tint(glyph) }
                        else { Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.footnote.weight(.bold)) }
                    }
                    .frame(width: 32, height: 32)
                    .foregroundStyle(glyph)
                    .background(accent, in: Circle())
                }
                .buttonStyle(.plain)
                .disabled(attachment.url == nil)
                .accessibilityLabel(player.isPlaying ? "Pause voice note" : "Play voice note")
                GeometryReader { geo in
                    ModulaWaveformView(
                        levels: attachment.waveform.isEmpty ? Array(repeating: 0.3, count: 32) : attachment.waveform.map { CGFloat($0) },
                        tint: accent,
                        progress: player.progress
                    )
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    // Tap a spot to jump there; drag sideways to scrub (no zero-distance drag racing the bubble's long-press).
                    .onTapGesture(coordinateSpace: .local) { location in
                        guard let url = attachment.url, geo.size.width > 0 else { return }
                        Task { await player.seek(to: location.x / geo.size.width, url: url, client: app.client) }
                    }
                    .gesture(
                        DragGesture(minimumDistance: 10)
                            .onEnded { value in
                                guard let url = attachment.url, geo.size.width > 0 else { return }
                                Task { await player.seek(to: value.location.x / geo.size.width, url: url, client: app.client) }
                            }
                    )
                }
                .frame(width: 120, height: 24)
                .accessibilityElement()
                .accessibilityLabel("Playback position")
                .accessibilityValue("\(Int(player.progress * 100)) percent")
                .accessibilityAdjustableAction { direction in
                    guard let url = attachment.url else { return }
                    let step: CGFloat = direction == .increment ? 0.1 : -0.1
                    Task { await player.seek(to: player.progress + step, url: url, client: app.client) }
                }
                // Counts up while playing (or paused part-way), shows the full length otherwise.
                Text(verbatim: MessageVoiceClock.label(durationMs: duration, progress: player.progress, active: player.isPlaying || player.progress > 0))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(accent.opacity(0.7))
                    .contentTransition(.numericText())
                    .fixedSize()
                if incoming && !MessageVoicePlayedStore.shared.isPlayed(attachment.id) {
                    MessageVoiceUnplayedDot(tint: accent)
                }
                Button { player.cycleRate() } label: {
                    Text(player.rate == 1 ? "1×" : (player.rate == 1.5 ? "1.5×" : "2×"))
                        .font(.caption2.weight(.bold).monospacedDigit())
                        .foregroundStyle(accent)
                        .padding(.horizontal, 6)
                        .frame(minWidth: 34, minHeight: 22)
                        .background(Capsule().fill(accent.opacity(0.14)))
                        .fixedSize()
                }
                .buttonStyle(.plain)
                .frame(minHeight: 32)
                .accessibilityLabel("Playback speed \(player.rate == 1 ? "normal" : (player.rate == 1.5 ? "one and a half times" : "double"))")
            }
            transcriptArea
        }
        .padding(.horizontal, 6)
        .padding(.vertical, ModulaSpacing.xxs)
        .accessibilityIdentifier("messages.voice")
    }

    @ViewBuilder
    private var transcriptArea: some View {
        let open = transcripts.expanded.contains(attachment.id)
        Button {
            withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) { transcripts.toggle(attachment, client: app.client) }
        } label: {
            Label(open ? "Hide transcript" : "View transcript", systemImage: "text.quote")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(accent.opacity(0.75))
                .frame(minHeight: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("messages.voice.transcript")
        if open {
            Group {
                switch transcripts.phase(attachment.id) {
                case .idle, .working:
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.mini).tint(accent)
                        Text("Transcribing on this iPhone…")
                    }
                case .done(let text):
                    VStack(alignment: .leading, spacing: 4) {
                        Text(text).textSelection(.enabled)
                        // Recognition is a reading aid, not the message: names
                        // and numbers are exactly what it gets wrong.
                        Text("Made on this iPhone. Names and numbers may be wrong — listen before relying on it.")
                            .font(.caption2)
                            .foregroundStyle(accent.opacity(0.65))
                        Button("Remove transcript") { transcripts.remove(attachment.id) }
                            .font(.caption2.weight(.semibold))
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("messages.voice.transcript.remove")
                    }
                case .failed(let message):
                    Text(message)
                }
            }
            .font(.footnote)
            .foregroundStyle(accent.opacity(0.9))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: 240, alignment: .leading)
            .padding(.bottom, ModulaSpacing.xxs)
            .transition(.opacity)
        }
    }
}

// MARK: - Presence (34)

struct MessagePresenceLabel: View {
    let item: PresenceItem?
    var hiddenByPrivacy: Bool

    var body: some View {
        if hiddenByPrivacy {
            EmptyView()
        } else if let item {
            switch item.status {
            case .online:
                Text("Online").font(.caption2).foregroundStyle(.secondary)
            case .hidden:
                EmptyView()
            case .offline:
                if let last = item.lastActiveAt {
                    Text("Last seen \(MessageTimeline.label(for: last))").font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }
}

// MARK: - New group (27)

struct NewGroupView: View {
    var presentedAsSheet = false
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var description = ""
    @State private var query = ""
    @State private var people: [DiscoverPerson] = []
    @State private var selected: [DiscoverPerson] = []
    @State private var busy = false
    @State private var error: String?
    @State private var peopleLoading = true
    @State private var searchingPeople = false
    @State private var peopleError: String?
    /// Someone chosen cannot be added and the server does not say
    /// who; a partial group happens only on an explicit yes.
    @State private var confirmPartial = false
    @State private var busyLabel = "Creating group…"

    /// Same language as the "A little hello." picker it is reached
    /// from (2026-12-16 overhaul): the same faces, the same rows, a
    /// chosen person unmistakably chosen. Same people and search;
    /// creation was rebuilt the next day, when one unmessageable
    /// suggested person was failing every group (chat group P0).
    /// A cap the server has not named yet (0) is not a cap of zero
    /// people: the server still enforces its own limit.
    private var capacity: Int { max(0, app.messaging.capabilities.maxGroupMembers - 1) }
    private var isFull: Bool { capacity > 0 && selected.count >= capacity }

    /// The handle is the identity here, never the row id: suggested
    /// people and search hits carry different id spaces for the
    /// same person, and the groups route accepts handles only.
    private func handle(of person: DiscoverPerson) -> String {
        GroupCreationRules.canonicalHandle(person.handle)
    }

    private func isOwn(_ person: DiscoverPerson) -> Bool {
        guard let own = app.profile.ownProfile else { return false }
        return handle(of: person) == GroupCreationRules.canonicalHandle(own.handle)
            || person.id == own.id
            || (own.actorID != nil && person.id == own.actorID)
    }

    private var candidates: [GroupCreationCandidate] {
        GroupCreationRules.candidates(
            selected.map { GroupCreationCandidate(handle: $0.handle, displayName: $0.displayName) },
            ownHandle: app.profile.ownProfile?.handle)
    }

    /// Why Create is off, in words on screen — a greyed button with
    /// no reason was half of the original fault.
    private var disabledReason: String? {
        if busy { return nil }
        let named = !GroupCreationRules.cleanTitle(title).isEmpty
        switch (named, candidates.isEmpty) {
        case (false, true): return "Add a group name and choose at least one person."
        case (false, false): return "Add a group name."
        case (true, true): return "Choose at least one person."
        case (true, false): return nil
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("New group")
                        .font(.system(.title2, design: .rounded).weight(.bold))
                        .accessibilityAddTraits(.isHeader)
                    Text("Name it, then bring your people in. Group chats are Standard chats.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 10) {
                    TextField("Group name", text: $title)
                        .font(.body.weight(.medium))
                        .padding(.horizontal, 14)
                        .frame(minHeight: 50)
                        .background(Color.primary.opacity(0.05),
                                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .submitLabel(.next)
                        .accessibilityIdentifier("messages.newGroup.name")
                    TextField("Description (optional)", text: $description, axis: .vertical)
                        .lineLimit(1...4)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 13)
                        .background(Color.primary.opacity(0.05),
                                    in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .accessibilityIdentifier("messages.newGroup.description")
                }

                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline) {
                        Text("People")
                            .font(.system(.headline, design: .rounded))
                            .accessibilityAddTraits(.isHeader)
                        Spacer()
                        if !selected.isEmpty {
                            Text(capacity > 0 ? "\(selected.count) of \(capacity) chosen"
                                              : "\(selected.count) chosen")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                    MessagesGlassSearchField(text: $query, prompt: "Name or @handle")
                    if !selected.isEmpty { chosenRail }
                    if isFull {
                        Text("This group is full. Remove someone to add another person.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    peopleList
                }

            }
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.top, 4)
            .padding(.bottom, 28)
            .frame(maxWidth: 640, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .modulaSoftScrollEdge()
        // Progress, the error, or why Create is off: pinned in the
        // safe area, so the keyboard can never cover the answer.
        .safeAreaInset(edge: .bottom) { creationStatus }
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if presentedAsSheet {
                ToolbarItem(placement: .cancellationAction) {
                    ModulaGlassIconButton(title: "Close", systemImage: "xmark", size: 36) { dismiss() }
                }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button(busy ? "Creating…" : "Create") { Task { await create() } }
                    .font(.subheadline.weight(.semibold))
                    .disabled(disabledReason != nil || busy)
                    .accessibilityHint(disabledReason ?? "")
                    .accessibilityIdentifier("messages.newGroup.create")
            }
        }
        .task { await loadPeople() }
        .task(id: query) {
            let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !q.isEmpty else { searchingPeople = false; return }
            searchingPeople = true
            peopleError = nil
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            await searchPeople(q)
            guard !Task.isCancelled else { return }
            searchingPeople = false
        }
        .alert("Someone can't be added", isPresented: $confirmPartial) {
            Button("Create with everyone who can") { Task { await create(sequential: true) } }
            Button("Keep choosing", role: .cancel) {}
        } message: {
            Text("One or more people you chose can't be added to a group right now, and modula doesn't say who. Create the group with everyone who can be added? Anyone left out will be named in the group.")
        }
        .onChange(of: title) { _, _ in error = nil }
        .accessibilityIdentifier("messages.newGroup")
    }

    @ViewBuilder
    private var creationStatus: some View {
        if busy {
            statusBar {
                ProgressView().controlSize(.small)
                Text(busyLabel).font(.subheadline).foregroundStyle(.secondary)
            }
            .accessibilityIdentifier("messages.newGroup.progress")
        } else if let error {
            statusBar {
                Image(systemName: "exclamationmark.circle.fill")
                    .foregroundStyle(.red)
                    .accessibilityHidden(true)
                Text(error).font(.subheadline)
            }
            .accessibilityIdentifier("messages.newGroup.error")
        } else if let disabledReason {
            statusBar {
                Text(disabledReason).font(.subheadline).foregroundStyle(.secondary)
            }
            .accessibilityIdentifier("messages.newGroup.disabledReason")
        }
    }

    private func statusBar<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 10) {
            content()
            Spacer(minLength: 0)
        }
        .padding(.horizontal, ModulaLayout.contentInset)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.bar)
        .accessibilityElement(children: .combine)
    }

    /// Who is in, as faces you can tap to take back out.
    private var chosenRail: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 14) {
                ForEach(selected) { person in
                    Button {
                        HapticEngine.shared.play(.selection)
                        error = nil
                        selected.removeAll { handle(of: $0) == handle(of: person) }
                    } label: {
                        VStack(spacing: 5) {
                            HelloAvatar(name: person.displayName, handle: person.handle,
                                        url: person.avatarURL, size: 52,
                                        isOrganisation: HelloPickerRules.isOrganisation(
                                            kind: person.kind, isPage: person.page != nil))
                                .overlay(alignment: .topTrailing) {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 17))
                                        .symbolRenderingMode(.palette)
                                        .foregroundStyle(.white, Color.secondary)
                                        .offset(x: 3, y: -3)
                                }
                            Text(person.displayName.split(separator: " ").first.map(String.init)
                                 ?? person.displayName)
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                                .frame(maxWidth: 64)
                        }
                    }
                    .buttonStyle(ModulaPressStyle(scale: 0.94, haptic: nil))
                    .accessibilityLabel("Remove \(person.displayName)")
                }
            }
            .padding(.vertical, 4)
            .padding(.horizontal, 2)
        }
        .modulaHorizontalRail()
    }

    @ViewBuilder
    private var peopleList: some View {
        if peopleLoading || (searchingPeople && filtered.isEmpty) {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text(peopleLoading ? "Loading people…" : "Searching people…")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            .padding(.vertical, 8)
        } else if let peopleError {
            HStack(spacing: 12) {
                Image(systemName: "wifi.slash").foregroundStyle(.secondary).accessibilityHidden(true)
                Text(peopleError).font(.subheadline).foregroundStyle(.secondary)
                Spacer()
                Button("Try again") {
                    let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
                    Task { if q.isEmpty { await loadPeople() } else { await searchPeople(q) } }
                }
                .font(.subheadline.weight(.semibold))
            }
            .padding(.vertical, 8)
        } else if filtered.isEmpty {
            Text(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                 ? "No people to add yet."
                 : "No people match that search.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .padding(.vertical, 8)
        }
        ForEach(filtered) { person in
            let chosen = selected.contains(where: { handle(of: $0) == handle(of: person) })
            MessagePersonRow(
                name: person.displayName,
                handle: person.handle,
                avatarURL: person.avatarURL,
                context: HelloPickerRules.personContext(followsViewer: person.followsViewer,
                                                        isFollowing: person.isFollowing,
                                                        bio: person.bio),
                kindLabel: HelloPickerRules.kindLabel(kind: person.kind, isPage: person.page != nil,
                                                      pageCategory: person.page?.category),
                isOrganisation: HelloPickerRules.isOrganisation(kind: person.kind,
                                                                 isPage: person.page != nil),
                badge: person.effectiveBadge,
                affiliations: person.affiliations,
                emphasis: .standard,
                selected: chosen,
                disabledHint: !chosen && isFull
                    ? "This group is full. Remove someone to add another person." : nil
            ) {
                error = nil
                if chosen {
                    selected.removeAll { handle(of: $0) == handle(of: person) }
                } else if !isFull {
                    selected.append(person)
                }
            }
            .opacity(!chosen && isFull ? 0.45 : 1)
            .accessibilityIdentifier("messages.newGroup.person.\(person.handle)")
        }
    }

    /// A failed load is not an empty address book: it says so and offers a
    /// retry, instead of the old `try? … ?? []` blank People section.
    private func loadPeople() async {
        peopleLoading = true
        do {
            people = try await GreenfieldDiscoverRepository(client: app.client).people(cursor: nil).items
                .filter { !ActivitySuggestedPeople.isFixture($0) }
            peopleError = nil
        } catch {
            if !Task.isCancelled { peopleError = "Couldn't load people. Check your connection and try again." }
        }
        peopleLoading = false
    }

    private func searchPeople(_ q: String) async {
        do {
            let page = try await GreenfieldDiscoverRepository(client: app.client).search(query: q, entityType: "profile", cursor: nil)
            guard !Task.isCancelled else { return }
            let found = page.results.compactMap(\.person).filter { !handle(of: $0).isEmpty && !isOwn($0) }
            // Merge search hits into the list so they can be
            // selected, once per handle: a search hit and a
            // suggested row can be one person under two ids.
            for person in found where !people.contains(where: { handle(of: $0) == handle(of: person) }) {
                people.append(person)
            }
            peopleError = nil
        } catch {
            if !Task.isCancelled { peopleError = "Couldn't search people. Check your connection and try again." }
        }
    }

    private var filtered: [DiscoverPerson] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        var seen: Set<String> = []
        return people.filter { person in
            let handle = handle(of: person)
            // No handle, no group: the route accepts nothing else,
            // so a handle-less row is never offered as addable.
            guard !handle.isEmpty, !isOwn(person), seen.insert(handle).inserted else { return false }
            return needle.isEmpty
                || HelloPickerRules.matches(query: needle, name: person.displayName, handle: person.handle)
        }
    }

    /// Bulk first; `sequential` is only ever the confirmation's
    /// yes. Name, description and choices stay exactly as typed
    /// through every failure, so nothing has to be picked again.
    private func create(sequential: Bool = false) async {
        guard !busy else { return }
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder),
                                        to: nil, from: nil, for: nil)
        error = nil
        busyLabel = sequential ? "Creating the group and adding people one by one…" : "Creating group…"
        busy = true
        defer { busy = false }
        let own = app.profile.ownProfile?.handle
        let outcome = sequential
            ? await app.messaging.createGroupWithAvailable(title: title, description: description,
                                                           candidates: candidates, ownHandle: own)
            : await app.messaging.createGroup(title: title, description: description,
                                              candidates: candidates, ownHandle: own)
        switch outcome {
        case .created(let conversation, _, _):
            // Anyone left out is already named in the thread's own
            // scoped banner by the store; open the group itself.
            if presentedAsSheet { dismiss() }
            app.navigation.push(.messages(.conversation(conversation.id)))
        case .needsConfirmation:
            confirmPartial = true
        case .nobodyAvailable(let people):
            error = GroupCreationRules.nobodyAvailableMessage(people)
        case .failed(let message):
            error = message
        }
    }
}

// MARK: - Group info (28)

struct GroupInfoView: View {
    let conversationID: ConversationID
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var title: String = ""
    @State private var description: String = ""
    @State private var addQuery = ""
    @State private var confirmLeave = false
    @State private var loading = true
    @State private var error: String?
    /// A cached group is on screen but its refresh did not land, so
    /// what is shown is never presented as current.
    @State private var refreshError: String?
    /// What the name and description fields were last filled with
    /// from a group, so a refresh can update untouched fields without
    /// ever taking back anything typed since.
    @State private var seededTitle: String?
    @State private var seededDescription: String?

    private var group: GroupDetail? { app.messaging.groups[conversationID] }

    var body: some View {
        List {
            if let group {
                if let error {
                    Section { Text(error).foregroundStyle(.red) }
                }
                if let refreshError {
                    Section {
                        Text(refreshError).foregroundStyle(.secondary)
                        Button("Try again") { Task { await load() } }
                            .disabled(loading)
                    }
                }
                if group.canAdmin {
                    Section("Group") {
                        TextField("Name", text: $title)
                        TextField("Description", text: $description, axis: .vertical)
                        Button("Save") {
                            let name = title
                            let details = description.isEmpty ? nil : description
                            perform("Couldn't update this group.") {
                                await app.messaging.renameGroup(conversationID, title: name, description: details)
                            }
                        }
                        .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                } else {
                    Section("Group") {
                        Text(group.title)
                        if let description = group.description, !description.isEmpty { Text(description).foregroundStyle(.secondary) }
                    }
                }
                Section("Members · \(group.members.filter { $0.state == "active" }.count)") {
                    ForEach(group.members.filter { $0.state == "active" }) { member in
                        HStack(alignment: .center, spacing: ModulaSpacing.sm) {
                            ModulaAvatar(initials: member.participant.initials, url: member.participant.avatarURL, size: 36)
                            VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                                Text(member.isMe ? "You" : member.participant.displayName)
                                Text(member.role.title).font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if group.isOwner, !member.isMe {
                                Menu("Role") {
                                    Button("Member") { perform("Couldn't change this role.") { await app.messaging.setGroupRole(conversationID, actor: member.participant.id, role: .member) } }
                                    Button("Admin") { perform("Couldn't change this role.") { await app.messaging.setGroupRole(conversationID, actor: member.participant.id, role: .admin) } }
                                    Button("Make owner") { perform("Couldn't change this role.") { await app.messaging.setGroupRole(conversationID, actor: member.participant.id, role: .owner) } }
                                }
                            }
                            if group.canAdmin, !member.isMe, !(member.role == .owner), !(member.role == .admin && !group.isOwner) {
                                Button("Remove", role: .destructive) {
                                    perform("Couldn't remove this person.") {
                                        await app.messaging.removeGroupMember(conversationID, actor: member.participant.id)
                                    }
                                }
                                .font(.caption)
                            }
                        }
                    }
                }
                if group.canAdmin {
                    Section("Add people") {
                        HStack {
                            TextField("Handle", text: $addQuery)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                            Button("Add") {
                                let handle = addQuery.trimmingCharacters(in: CharacterSet(charactersIn: "@"))
                                guard !handle.isEmpty else { return }
                                // The typed handle stays until the server accepts it.
                                perform("Couldn't add people to this group.", onSuccess: { addQuery = "" }) {
                                    await app.messaging.addGroupMembers(conversationID, handles: [handle])
                                }
                            }
                        }
                    }
                }
                Section {
                    Button("Leave group", role: .destructive) { confirmLeave = true }
                }
            } else if loading {
                ProgressView("Loading group info…")
            } else {
                Section {
                    Text(error ?? "This group isn't available right now.").foregroundStyle(.secondary)
                    Button("Try again") { Task { await load() } }
                }
            }
        }
        .navigationTitle("Group info")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .confirmationDialog("Leave this group?", isPresented: $confirmLeave, titleVisibility: .visible) {
            Button("Leave", role: .destructive) {
                Task {
                    let before = app.messaging.actionError
                    if await app.messaging.leaveGroup(conversationID) {
                        dismiss()
                        app.navigation.open(.messages(.inbox))
                    } else {
                        error = message(after: before, fallback: "Couldn't leave this group.")
                    }
                }
            }
        }
        .accessibilityIdentifier("messages.groupInfo")
    }

    private func load() async {
        loading = true
        let before = app.messaging.actionError
        let outcome = await app.messaging.loadGroup(conversationID)
        loading = false
        guard let group = app.messaging.groups[conversationID] else {
            // loadGroup also returns without an error when groups are not on
            // this server, so a failure must never spin forever.
            // Cancellation writes no error.
            if outcome != .cancelled {
                error = message(after: before, fallback: "Couldn't load group info.")
            }
            return
        }
        switch outcome {
        case .loaded:
            if fieldsUntouched { seedFields(from: group) }
            error = nil
            refreshError = nil
        case .failed:
            // The cached group stays usable, but it is not passed off
            // as current, and anything typed since it loaded stays.
            if seededTitle == nil { seedFields(from: group) }
            refreshError = "Couldn't refresh this group. What's shown may not be up to date."
        case .cancelled:
            if seededTitle == nil { seedFields(from: group) }
        }
    }

    private var fieldsUntouched: Bool {
        seededTitle == nil || (title == seededTitle && description == seededDescription)
    }

    private func seedFields(from group: GroupDetail) {
        title = group.title
        description = group.description ?? ""
        seededTitle = title
        seededDescription = description
    }

    /// The store's error from THIS call, never a stale one left by an
    /// earlier chat: guard refusals return false without setting it.
    private func message(after before: String?, fallback: String) -> String {
        guard let current = app.messaging.actionError, current != before else { return fallback }
        return current
    }

    private func perform(_ fallback: String, onSuccess: (@MainActor () -> Void)? = nil, _ operation: @escaping @MainActor () async -> Bool) {
        Task {
            let before = app.messaging.actionError
            if await operation() {
                error = nil
                onSuccess?()
            } else {
                error = message(after: before, fallback: fallback)
            }
        }
    }
}


// MARK: - Read-receipt avatars (groups)

/// Up to three stacked reader faces (+n) under your latest message in a group. Loads the
/// Seen-by receipts quietly when the delivery state changes; tap opens the full list.
struct MessageReadAvatarStack: View {
    let message: Message
    var onOpen: () -> Void
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        let readers = app.messaging.receiptsByMessage[message.id]?.readBy.map(\.participant) ?? []
        Group {
            if !readers.isEmpty {
                Button(action: onOpen) {
                    HStack(spacing: -5) {
                        ForEach(readers.prefix(3)) { person in
                            ModulaAvatar(initials: person.initials, url: person.avatarURL, size: 16, name: person.displayName)
                                .overlay(Circle().stroke(Color(uiColor: .systemBackground), lineWidth: 1.5))
                        }
                        if readers.count > 3 {
                            Text("+\(readers.count - 3)")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.leading, ModulaSpacing.xs)
                                .fixedSize()
                        }
                    }
                    .frame(minHeight: 24)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(readers.count == 1 ? "Seen by \(readers[0].displayName)" : "Seen by \(readers.count) people")
                .accessibilityHint("Shows who has read this")
                .transition(.scale.combined(with: .opacity))
            }
        }
        .task(id: "\(message.id)-\(message.delivery.rawValue)") {
            await app.messaging.loadReceipts(message, quiet: true)
        }
    }
}

// MARK: - Per-chat notification presets

/// Chat info › Notifications: server levels (All / Mentions only / Nothing) when offered, plus
/// timed mute presets (1 hour · 8 hours · 1 week · until I unmute) and Unmute.
struct ChatNotificationPresetsMenu<Label: View>: View {
    let conversationID: ConversationID
    @ViewBuilder var label: (_ title: String, _ symbol: String, _ value: String) -> Label
    @Environment(AppEnvironment.self) private var app

    private var conversation: Conversation? { app.messaging.conversation(id: conversationID) }

    private var summary: String {
        guard let conversation else { return "All messages" }
        if conversation.isMuted {
            if let until = app.messaging.muteUntilDate(for: conversationID) {
                return "Muted until \(until.formatted(Calendar.current.isDateInToday(until) ? .dateTime.hour().minute() : .dateTime.weekday(.abbreviated).hour().minute()))"
            }
            return "Muted"
        }
        if let level = conversation.notificationLevel, level != "all" { return MessagingNotificationLevel.title(level) }
        return "All messages"
    }

    var body: some View {
        let levels = app.messaging.capabilities.features4.notificationLevels
        Menu {
            if !levels.isEmpty {
                Section("Notify me about") {
                    ForEach(levels, id: \.self) { level in
                        Button {
                            Task { await app.messaging.setNotificationLevel(conversationID, level: level) }
                            HapticEngine.shared.play(.selection)
                        } label: {
                            SwiftUI.Label(MessagingNotificationLevel.title(level),
                                          systemImage: (conversation?.notificationLevel ?? "all") == level ? "checkmark" : MessagingNotificationLevel.icon(level))
                        }
                    }
                }
            }
            if app.messaging.capabilities.mute {
                Section("Mute") {
                    if conversation?.isMuted == true {
                        Button("Unmute", systemImage: "bell") {
                            Task { await app.messaging.unmuteNow(conversationID) }
                            HapticEngine.shared.play(.selection)
                        }
                    }
                    ForEach(MessageMuteDuration.allCases) { duration in
                        Button(duration.title, systemImage: duration == .forever ? "bell.slash" : "clock") {
                            Task { await app.messaging.mute(id: conversationID, for: duration) }
                            HapticEngine.shared.play(.selection)
                        }
                    }
                }
            }
        } label: {
            label("Notifications", conversation?.isMuted == true ? "bell.slash" : "bell", summary)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("messages.info.notifications")
    }
}
