import AVFoundation
import CoreLocation
import MapKit
import UniformTypeIdentifiers
import SwiftUI

/// Everything a posted comment can carry beyond text.
struct CommentMediaContent: View {
    let media: [SocialCommentMedia]
    /// A comment inherits its post's audience, so its files carry it.
    let postID: SocialPostID
    var votePaused = false
    var onVote: ((Int?) -> Void)? = nil

    var body: some View {
        let visual = media.filter(\.isVisualMedia)
        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
            if !visual.isEmpty { CommentMediaGrid(media: visual) }
            ForEach(media.filter { !$0.isVisualMedia }) { item in
                switch item.kind {
                case .sticker:
                    ModulaStickerView(emoji: item.emoji ?? "⭐️", size: 110)
                        .accessibilityLabel("\(item.label ?? "Sticker") sticker")
                case .poll:
                    if let poll = item.poll { CommentPollView(poll: poll, votePaused: votePaused, onVote: onVote) }
                case .voice:
                    CommentVoicePlayer(url: item.url, durationMs: item.durationMs ?? 0, waveform: item.waveform)
                case .file:
                    CommentFileRow(url: item.url, name: item.fileName ?? "File", byteSize: item.byteSize, mimeType: item.mimeType, postID: postID)
                case .location:
                    if let lat = item.latitude, let lng = item.longitude {
                        CommentLocationCard(coordinate: CLLocationCoordinate2D(latitude: lat, longitude: lng), name: item.label)
                    }
                default:
                    EmptyView()
                }
            }
        }
    }
}

// MARK: - Poll

struct CommentPollView: View {
    let poll: CommentPoll
    /// While a non-primary identity is acting the vote will pause,
    /// so no selection haptic may confirm a vote never sent.
    var votePaused = false
    var onVote: ((Int?) -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var showsResults: Bool { poll.viewerVote != nil || poll.closed }

    var body: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
            Label(poll.question, systemImage: "chart.bar.xaxis").font(.subheadline.weight(.semibold))
            ForEach(Array(poll.options.enumerated()), id: \.offset) { index, option in
                let count = poll.counts.indices.contains(index) ? poll.counts[index] : 0
                let fraction = poll.totalVotes > 0 ? Double(count) / Double(poll.totalVotes) : 0
                Button {
                    guard !poll.closed else { return }
                    onVote?(poll.viewerVote == index ? nil : index)
                    if !votePaused { HapticEngine.shared.play(.selection) }
                } label: {
                    HStack {
                        if poll.viewerVote == index { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.primary) }
                        Text(option).font(.subheadline).lineLimit(2)
                        Spacer()
                        if showsResults { Text("\(Int((fraction * 100).rounded()))%").font(.caption.monospacedDigit().weight(.semibold)) }
                    }
                    .padding(.horizontal, ModulaSpacing.sm)
                    .frame(minHeight: 40)
                    .background(alignment: .leading) {
                        GeometryReader { proxy in
                            Capsule().fill(Color.accentColor.opacity(poll.viewerVote == index ? 0.28 : 0.14))
                                .frame(width: showsResults ? max(proxy.size.width * fraction, 0) : 0)
                                .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.8), value: fraction)
                        }
                    }
                    .overlay(Capsule().stroke(Color.primary.opacity(0.12)))
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .disabled(onVote == nil || poll.closed)
                .accessibilityLabel(showsResults ? "\(option), \(Int((fraction * 100).rounded())) percent" : option)
                .accessibilityAddTraits(poll.viewerVote == index ? .isSelected : [])
            }
            Text(footer).font(.caption).foregroundStyle(.secondary)
        }
        .padding(ModulaSpacing.sm)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("comment.poll")
    }

    private var footer: String {
        let votes = poll.totalVotes == 1 ? "1 vote" : "\(poll.totalVotes) votes"
        if poll.closed { return "\(votes) · Final results" }
        if let closesAt = poll.closesAt { return "\(votes) · Ends \(closesAt.formatted(.relative(presentation: .named)))" }
        return votes
    }
}

/// Sheet for creating a poll (2–4 options, optional duration).
struct CommentPollCreator: View {
    var onCreate: (_ question: String, _ options: [String], _ hours: Int?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var question = ""
    @State private var options = ["", ""]
    @State private var hours: Int? = 24
    @FocusState private var focusedField: Int?

    private var valid: Bool {
        let filled = options.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        return !question.trimmingCharacters(in: .whitespaces).isEmpty && filled.count >= 2 && Set(filled.map { $0.lowercased() }).count == filled.count
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Question") {
                    TextField("Ask something…", text: $question, axis: .vertical)
                        .focused($focusedField, equals: -1)
                }
                Section("Options") {
                    ForEach(options.indices, id: \.self) { index in
                        HStack {
                            TextField("Option \(index + 1)", text: $options[index])
                                .focused($focusedField, equals: index)
                            if options.count > 2 {
                                Button(role: .destructive) { options.remove(at: index) } label: { Image(systemName: "minus.circle.fill") }
                                    .buttonStyle(.plain).foregroundStyle(.red)
                                    .accessibilityLabel("Remove option \(index + 1)")
                            }
                        }
                    }
                    if options.count < 4 {
                        Button { options.append(""); focusedField = options.count - 1 } label: { Label("Add option", systemImage: "plus.circle.fill") }
                    }
                }
                Section("Length") {
                    Picker("Poll length", selection: $hours) {
                        Text("1 hour").tag(Int?.some(1))
                        Text("1 day").tag(Int?.some(24))
                        Text("3 days").tag(Int?.some(72))
                        Text("1 week").tag(Int?.some(168))
                        Text("No end").tag(Int?.none)
                    }
                }
            }
            .navigationTitle("New poll")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        onCreate(question.trimmingCharacters(in: .whitespaces), options.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }, hours)
                        HapticEngine.shared.play(.success)
                        dismiss()
                    }
                    .disabled(!valid)
                }
            }
            .onAppear { focusedField = -1 }
        }
        .accessibilityIdentifier("comment.poll.creator")
    }
}

// MARK: - Voice

/// Find 240, comment voice notes only: pure scrub maths. Chat bubbles
/// already scrub; a comment note could only play from the start, at one
/// speed, over flat invented bars when the server sent no peaks.
enum CommentVoiceScrub {
    /// Nil when the track has no width to scrub in, never a guessed jump.
    static func fraction(x: CGFloat, width: CGFloat) -> CGFloat? {
        guard width > 0, x.isFinite else { return nil }
        return min(1, max(0, x / width))
    }

    /// The far end stops just short of the duration, so scrubbing to the
    /// end does not finish the note under the person's finger.
    static func seekTime(fraction: CGFloat, duration: TimeInterval) -> TimeInterval {
        guard duration > 0 else { return 0 }
        let clamped = min(1, max(0, fraction.isFinite ? fraction : 0))
        return min(duration * Double(clamped), max(0, duration - 0.05))
    }

    static func nextRate(_ rate: Float) -> Float {
        rate == 1 ? 1.5 : (rate == 1.5 ? 2 : 1)
    }

    static func rateTitle(_ rate: Float) -> String {
        rate == 1 ? "1×" : (rate == 1.5 ? "1.5×" : "2×")
    }

    /// The peaks the recording actually sent, clamped to their stated
    /// 0...100 range. Nil when none were sent: the player then draws a
    /// plain progress track, never bars pretending to be a waveform.
    static func levels(_ waveform: [Int]) -> [CGFloat]? {
        guard !waveform.isEmpty else { return nil }
        return waveform.map { CGFloat(min(100, max(0, $0))) / 100 }
    }
}

@MainActor
fileprivate final class CommentAudioPlayer: NSObject, ObservableObject, AVAudioPlayerDelegate {
    @Published var isPlaying = false
    @Published var progress: CGFloat = 0
    @Published var loading = false
    @Published var rate: Float = 1
    private var player: AVAudioPlayer?
    private var timer: Timer?
    /// Find 240: one comment note at a time. Weak, so a dismissed row
    /// never keeps a player alive to be paused later.
    private static weak var playing: CommentAudioPlayer?

    func toggle(url: URL, client: GreenfieldClient) async {
        if let player {
            if player.isPlaying { pause() } else { play(player) }
            return
        }
        guard let player = await prepare(url: url, client: client) else { return }
        play(player)
    }

    /// Scrubbing seeks, loading first if needed, without starting
    /// playback. The shown position only moves once the audio is really
    /// there, so a failed load never leaves a pretend position.
    func seek(to fraction: CGFloat, url: URL, client: GreenfieldClient) async {
        guard let player = await prepare(url: url, client: client), player.duration > 0 else { return }
        player.currentTime = CommentVoiceScrub.seekTime(fraction: fraction, duration: player.duration)
        progress = CGFloat(player.currentTime / player.duration)
    }

    func cycleRate() {
        rate = CommentVoiceScrub.nextRate(rate)
        player?.rate = rate
    }

    private func prepare(url: URL, client: GreenfieldClient) async -> AVAudioPlayer? {
        if let player { return player }
        guard !loading else { return nil }
        loading = true
        defer { loading = false }
        guard let data = try? await client.mediaData(from: url, maximumBytes: 20_000_000),
              let player = try? AVAudioPlayer(data: data) else { return nil }
        player.delegate = self
        player.enableRate = true
        player.rate = rate
        player.prepareToPlay()
        self.player = player
        return player
    }

    private func play(_ player: AVAudioPlayer) {
        if let other = Self.playing, other !== self { other.pause() }
        Self.playing = self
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
        if Self.playing === self { Self.playing = nil }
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
            if Self.playing === self { Self.playing = nil }
        }
    }
}

/// Find 240 on this surface, plus find 260 coverage here only: scrubbing
/// is never the only way in — the track is an adjustable accessibility
/// element and play and speed are plain named taps. Not claimed: a
/// mini-player on leaving, a remembered position across visits, haptic
/// second ticks, word-tap seeking, or anything about chat bubbles.
struct CommentVoicePlayer: View {
    let url: URL
    let durationMs: Int
    let waveform: [Int]
    @StateObject private var player = CommentAudioPlayer()
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 10) {
            Button {
                Task { await player.toggle(url: url, client: app.client) }
            } label: {
                Group {
                    if player.loading { ProgressView().controlSize(.small) }
                    else { Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").contentTransition(ModulaEffectGate.reduceMotion(reduceMotion) ? .identity : .symbolEffect(.replace)) }
                }
                .frame(width: 38, height: 38)
                .foregroundStyle(.white)
                .background(Color.accentColor, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(player.isPlaying ? "Pause voice note" : "Play voice note")
            GeometryReader { geo in
                Group {
                    if let levels = CommentVoiceScrub.levels(waveform) {
                        ModulaWaveformView(levels: levels, tint: .accentColor, progress: player.progress)
                    } else {
                        // No peaks were sent for this note, so a plain
                        // track says exactly that and no more.
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.accentColor.opacity(0.25))
                            Capsule().fill(Color.accentColor)
                                .frame(width: geo.size.width * min(1, max(0, player.progress)))
                        }
                        .frame(height: 5)
                        .frame(maxHeight: .infinity)
                    }
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                // Tap a spot to jump there; drag sideways to scrub, the
                // same gestures a chat voice bubble already uses, with no
                // zero-distance drag racing the row around it.
                .onTapGesture(coordinateSpace: .local) { location in
                    guard let fraction = CommentVoiceScrub.fraction(x: location.x, width: geo.size.width) else { return }
                    Task { await player.seek(to: fraction, url: url, client: app.client) }
                }
                .gesture(
                    DragGesture(minimumDistance: 10)
                        .onEnded { value in
                            guard let fraction = CommentVoiceScrub.fraction(x: value.location.x, width: geo.size.width) else { return }
                            Task { await player.seek(to: fraction, url: url, client: app.client) }
                        }
                )
            }
            .frame(minWidth: 70, maxWidth: .infinity)
            .frame(height: 28)
            .accessibilityElement()
            .accessibilityLabel("Playback position")
            .accessibilityValue("\(Int(player.progress * 100)) percent")
            .accessibilityAdjustableAction { direction in
                let step: CGFloat = direction == .increment ? 0.1 : -0.1
                Task { await player.seek(to: player.progress + step, url: url, client: app.client) }
            }
            Text(verbatim: MessageVoiceClock.label(durationMs: durationMs, progress: player.progress, active: player.isPlaying || player.progress > 0))
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize()
            Button { player.cycleRate() } label: {
                Text(CommentVoiceScrub.rateTitle(player.rate))
                    .font(.caption2.weight(.bold).monospacedDigit())
                    .padding(.horizontal, 6)
                    .frame(minWidth: 34, minHeight: 28)
                    .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                    .fixedSize()
            }
            .buttonStyle(.plain)
            .frame(minHeight: 44)
            .accessibilityLabel("Playback speed \(player.rate == 1 ? "normal" : (player.rate == 1.5 ? "one and a half times" : "double"))")
            .accessibilityInputLabels(["Playback speed", "Speed"])
        }
        .padding(ModulaSpacing.xs)
        .frame(maxWidth: 300)
        .modulaGlass(in: Capsule(), interactive: false)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("comment.voice")
    }
}

// MARK: - File

struct CommentFileRow: View {
    let url: URL
    let name: String
    let byteSize: Int?
    let mimeType: String?
    let postID: SocialPostID
    @State private var localURL: URL?
    @State private var loading = false
    @Environment(AppEnvironment.self) private var app

    private var symbol: String {
        if mimeType == "application/pdf" { return "doc.richtext.fill" }
        if mimeType?.hasPrefix("audio/") == true { return "waveform" }
        if mimeType?.contains("zip") == true { return "doc.zipper" }
        if mimeType?.contains("sheet") == true || mimeType?.contains("excel") == true { return "tablecells.fill" }
        return "doc.fill"
    }

    var body: some View {
        Button {
            Task { await open() }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.title2).foregroundStyle(Color.accentColor).frame(width: 36)
                VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                    Text(name).font(.subheadline.weight(.semibold)).lineLimit(1)
                    if let byteSize { Text(ByteCountFormatter.string(fromByteCount: Int64(byteSize), countStyle: .file)).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer()
                if loading { ProgressView().controlSize(.small) } else { Image(systemName: "arrow.down.circle").foregroundStyle(.secondary) }
            }
            .padding(10)
            .frame(maxWidth: 300)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: ModulaRadius.tile, style: .continuous))
        }
        .buttonStyle(.plain)
        // Modula's own preview, never QuickLook: the system preview's
        // share door would export a private post's comment file with
        // no audience check. Share here is the post's checked gate.
        .sheet(isPresented: Binding(
            get: { localURL != nil },
            set: { if !$0 { discardLocalCopy() } }
        )) {
            Group {
                ModulaSheet(sizing: .full) {
                    if let localURL {
                        ModulaLocalFilePreviewSheet(url: localURL, title: name, shareGate: .post(postID)) {
                            discardLocalCopy()
                        }
                    }
                }
            }
            .modulaSheetStyle()
        }
        .accessibilityLabel("File \(name)")
        .accessibilityHint("Opens a preview")
    }

    private func open() async {
        loading = true
        defer { loading = false }
        guard let data = try? await app.client.mediaData(from: url, maximumBytes: 50_000_000) else { return }
        // A fresh private directory per open, never the shared temp
        // root under the file's own name: two posts' files can share a
        // name, and the copy goes when the preview closes.
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("comment-file-\(UUID().uuidString)", isDirectory: true)
        var filename = (name as NSString).lastPathComponent
        if filename.isEmpty || filename == "." || filename == ".." { filename = "File" }
        if (filename as NSString).pathExtension.isEmpty,
           let ext = mimeType.flatMap({ UTType(mimeType: $0)?.preferredFilenameExtension }) {
            filename += ".\(ext)"
        }
        let destination = directory.appendingPathComponent(filename)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: destination, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } catch {
            try? FileManager.default.removeItem(at: directory)
            return
        }
        localURL = destination
    }

    private func discardLocalCopy() {
        if let localURL { try? FileManager.default.removeItem(at: localURL.deletingLastPathComponent()) }
        localURL = nil
    }
}

// MARK: - Location

struct CommentLocationCard: View {
    let coordinate: CLLocationCoordinate2D
    let name: String?

    var body: some View {
        Button {
            let item = MKMapItem(placemark: MKPlacemark(coordinate: coordinate))
            item.name = name
            item.openInMaps()
        } label: {
            VStack(alignment: .leading, spacing: 0) {
                Map(initialPosition: .region(MKCoordinateRegion(center: coordinate, latitudinalMeters: 900, longitudinalMeters: 900)), interactionModes: []) {
                    Marker(name ?? "Location", coordinate: coordinate)
                }
                .frame(height: 120)
                .allowsHitTesting(false)
                Label(name ?? "Shared location", systemImage: "mappin.and.ellipse")
                    .font(.caption.weight(.semibold))
                    .padding(10)
            }
            .frame(maxWidth: 280)
            .background(Color.primary.opacity(0.05))
            .clipShape(RoundedRectangle(cornerRadius: ModulaRadius.tile, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Location: \(name ?? "shared location"). Opens in Maps.")
    }
}

/// One-shot "share my location" with reverse-geocoded place name.
@MainActor
enum CommentLocation {
    static func current() async -> (CLLocationCoordinate2D, String?)? {
        let fetcher = CommentLocationFetcher()
        return await fetcher.current()
    }
}

@MainActor
fileprivate final class CommentLocationFetcher: NSObject, CLLocationManagerDelegate {
    private let manager = CLLocationManager()
    private var continuation: CheckedContinuation<CLLocation?, Never>?

    func current() async -> (CLLocationCoordinate2D, String?)? {
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyHundredMeters
        if manager.authorizationStatus == .notDetermined { manager.requestWhenInUseAuthorization() }
        let location: CLLocation? = await withCheckedContinuation { continuation in
            self.continuation = continuation
            manager.requestLocation()
        }
        guard let location else { return nil }
        let placemark = try? await CLGeocoder().reverseGeocodeLocation(location).first
        let name = placemark?.name ?? placemark?.locality
        return (location.coordinate, name)
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        Task { @MainActor in self.continuation?.resume(returning: locations.last); self.continuation = nil }
    }

    nonisolated func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        Task { @MainActor in self.continuation?.resume(returning: nil); self.continuation = nil }
    }

    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        Task { @MainActor in
            if status == .denied || status == .restricted { self.continuation?.resume(returning: nil); self.continuation = nil }
        }
    }
}

// MARK: - Reactions

struct CommentReactionChips: View {
    let reactions: [CommentReactionCount]
    let viewerReaction: String?
    var reactionPaused = false
    var onToggle: (String) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(reactions, id: \.type) { reaction in
                    let mine = reaction.type == viewerReaction
                    Button {
                        onToggle(reaction.type)
                        if !reactionPaused { HapticEngine.shared.play(.selection) }
                    } label: {
                        HStack(spacing: ModulaSpacing.xxs) {
                            Text(reaction.emoji)
                            Text("\(reaction.count)").font(.caption.monospacedDigit().weight(.semibold))
                                .contentTransition(.numericText())
                        }
                        .padding(.horizontal, 9)
                        .frame(minHeight: 30)
                        // Glass chip; yours gets a quiet primary ring (never accent).
                        .modulaGlass(in: Capsule(), interactive: true)
                        .overlay(Capsule().strokeBorder(Color.primary.opacity(mine ? 0.5 : 0), lineWidth: 1))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(reaction.type), \(reaction.count)")
                    .accessibilityAddTraits(mine ? .isSelected : [])
                }
            }
        }
        .modulaHorizontalRail()
        .accessibilityIdentifier("comment.reactions")
    }
}

// MARK: - Long-press menu (Telegram-style glass overlay)

/// Dims the conversation, lifts the comment, shows a reaction bar above and a glass action list below.
struct CommentActionOverlay<Actions: View>: View {
    let comment: SocialComment
    let viewerReaction: String?
    var onReact: (String) -> Void
    var onDismiss: () -> Void
    var reactionPaused = false
    @ViewBuilder var actions: () -> Actions
    @State private var appeared = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let local = ModulaLocalSticker.extract(comment.text)
        ZStack {
            // Full blur + dim: rows behind never compete with the menu.
            Group {
                if reduceTransparency { Color.black.opacity(0.6) } else { Rectangle().fill(.ultraThinMaterial).overlay(Color.black.opacity(0.3)) }
            }
            .ignoresSafeArea()
            .onTapGesture(perform: onDismiss)
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel("Close menu")

            VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                // Shared glass emoji strip (same component as posts and Reels), server reaction set.
                ModulaReactionPicker(
                    options: CommentReactionCount.allTypes.map {
                        ModulaEmojiReactionOption(id: $0, emoji: CommentReactionCount(type: $0, count: 0).emoji, title: $0.capitalized)
                    },
                    selectedID: viewerReaction,
                    emojiSize: 24,
                    slotWidth: 38,
                    onPick: { option in
                        onReact(option.id)
                        onDismiss()
                    },
                    paused: reactionPaused
                )
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("comment.reaction.strip")

                // One preview card: avatar + name + time on one line, then the content (text,
                // or the sticker itself; never a name-only card).
                VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                    HStack(spacing: ModulaSpacing.xs) {
                        ModulaAvatar(initials: comment.author?.initials ?? "?", url: comment.author?.avatarURL, size: 24)
                        Text(comment.author?.displayName ?? "Comment")
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        Text(ActivityRelativeTime.string(from: comment.createdAt))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if !local.text.isEmpty {
                        Text(CommentRichTextCache.attributed(local.text, reveal: false))
                            .font(.body)
                            .lineLimit(8)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if !local.stickers.isEmpty {
                        HStack(spacing: ModulaSpacing.xs) {
                            ForEach(Array(local.stickers.prefix(3).enumerated()), id: \.offset) { _, sticker in
                                ModulaLocalStickerView(sticker: sticker, size: 64)
                            }
                        }
                    } else if !comment.media.isEmpty {
                        Label("Attachment", systemImage: "paperclip").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous), interactive: false)
                .scaleEffect(appeared || reduceMotion ? 1 : 0.97)

                VStack(alignment: .leading, spacing: 0) {
                    actions()
                        .labelStyle(CommentMenuLabelStyle())
                        .buttonStyle(.plain)
                }
                .padding(.vertical, 6)
                .frame(width: 260, alignment: .leading)
                .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous), interactive: false)
            }
            .padding(.horizontal, 20)
            .frame(maxHeight: .infinity, alignment: .center)
            .offset(y: appeared || reduceMotion ? 0 : 12)
            .opacity(appeared || reduceMotion ? 1 : 0)
        }
        .onAppear {
            HapticEngine.shared.play(.contextOpen)
            withAnimation(.spring(response: 0.3, dampingFraction: 0.82)) { appeared = true }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape, onDismiss)
        .accessibilityIdentifier("comment.menu")
    }
}

private struct CommentMenuLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: ModulaSpacing.sm) {
            configuration.title.font(.body)
            Spacer()
            configuration.icon.font(.body).frame(width: 22)
        }
        .padding(.horizontal, ModulaSpacing.md)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}
