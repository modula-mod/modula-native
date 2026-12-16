import AVFoundation
import SwiftUI
import UIKit

// MARK: - Voice notes

struct ModulaVoiceNote: Equatable, Sendable {
    var fileURL: URL
    var durationMs: Int
    /// 0…100 amplitude samples (≤ 64) for the waveform.
    var waveform: [Int]
}

/// I09: why a recording stopped without the person asking it to. Every one of
/// these lands in the same review strip; none of them sends or discards.
enum ModulaVoiceNoteStop: Equatable, Sendable {
    case limit, interrupted, backgrounded

    var message: String {
        switch self {
        case .limit: "Recording stopped at the five-minute limit. Your voice note is here."
        case .interrupted: "Recording was interrupted. Your voice note is here."
        case .backgrounded: "Recording stopped when Modula left the screen. Your voice note is here."
        }
    }
}

/// A finished note nobody has decided about yet.
struct ModulaVoiceNoteReview: Equatable, Sendable {
    var note: ModulaVoiceNote
    var stop: ModulaVoiceNoteStop
}

/// I09: a recorder that could not start says so. `permissionDenied` used to be
/// set and read nowhere, and session and startup errors returned false in
/// silence, so the mic simply did nothing.
enum ModulaVoiceRecorderFailure: Equatable, Sendable {
    case permissionDenied, couldNotStart, alreadyRecording

    var message: String {
        switch self {
        case .permissionDenied: "Microphone is off for Modula, so voice notes can't record."
        case .couldNotStart: "Couldn't start recording. Nothing was recorded — try again."
        case .alreadyRecording: "A voice note is already recording in the red pill. Send or discard it first."
        }
    }
}

/// Hold-to-record voice notes: AAC in a temporary file, live metering for the waveform.
///
/// I09: a recording never ends in a send nobody asked for and never ends in
/// nothing. The five-minute limit, an audio interruption and leaving the
/// screen all stop into `review`, where the note waits to be sent, added or
/// discarded by hand; the limit used to call `finish()` and throw the note
/// away, leaving an unreferenced file in temporary storage.
@MainActor
final class ModulaVoiceRecorder: ObservableObject {
    static let maximumDuration: TimeInterval = 5 * 60

    @Published private(set) var isRecording = false
    @Published private(set) var levels: [CGFloat] = []
    @Published private(set) var elapsed: TimeInterval = 0
    @Published private(set) var review: ModulaVoiceNoteReview?
    @Published private(set) var failure: ModulaVoiceRecorderFailure?
    var permissionDenied: Bool { failure == .permissionDenied }

    private let limit: TimeInterval
    private let requestPermission: @MainActor () async -> Bool
    private var recorder: AVAudioRecorder?
    private var timer: Timer?
    private var samples: [CGFloat] = []
    private var startedAt = Date()
    private var observers: [NSObjectProtocol] = []

    init(limit: TimeInterval = ModulaVoiceRecorder.maximumDuration,
         requestPermission: @escaping @MainActor () async -> Bool = { await AVAudioApplication.requestRecordPermission() }) {
        self.limit = limit
        self.requestPermission = requestPermission
    }

    static func reachedLimit(elapsed: TimeInterval, limit: TimeInterval = maximumDuration) -> Bool {
        elapsed >= limit
    }

    func start() async -> Bool {
        guard !isRecording else { return true }
        // A note waiting for a decision is never recorded over: the strip is
        // the way out, and it is on screen wherever this recorder is used.
        guard review == nil else { return false }
        // Find 382: one microphone, one note. A note kept alive in the
        // recording layer blocks every other composer, by name, rather
        // than fighting it for the audio session.
        if let kept = ModulaRecordingLayer.shared.session, kept.recorder !== self {
            failure = .alreadyRecording
            return false
        }
        failure = nil
        let granted = await requestPermission()
        guard granted else { failure = .permissionDenied; return false }
        // Permission is an await: the person may have started (or been handed)
        // something else while the system prompt was up.
        guard !isRecording, review == nil else { return isRecording }
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP])
            try session.setActive(true)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("voice-\(UUID().uuidString).m4a")
            let settings: [String: Any] = [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 44_100,
                AVNumberOfChannelsKey: 1,
                AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
            ]
            let recorder = try AVAudioRecorder(url: url, settings: settings)
            recorder.isMeteringEnabled = true
            guard recorder.record() else {
                try? FileManager.default.removeItem(at: url)
                failure = .couldNotStart
                deactivateSession()
                return false
            }
            self.recorder = recorder
            samples = []
            levels = []
            startedAt = Date()
            elapsed = 0
            isRecording = true
            timer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] timer in
                // The owner is gone (sheet/row dismissed mid-recording or playback): stop the run-loop timer too.
                guard self != nil else { timer.invalidate(); return }
                Task { @MainActor in self?.tick() }
            }
            observeStops()
            return true
        } catch {
            failure = .couldNotStart
            deactivateSession()
            return false
        }
    }

    /// Installed for the length of one recording and removed with it, so a
    /// dismissed composer leaves nothing listening behind it.
    private func observeStops() {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            // Only the beginning: the end of a call must not resurrect a
            // recording, and the note is already safe in review by then.
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: raw) == .began else { return }
            MainActor.assumeIsolated { self?.stopForReview(.interrupted) }
        })
        observers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            // In place, not a Task: an enqueued one may not run before suspension.
            MainActor.assumeIsolated { self?.stopForReview(.backgrounded) }
        })
    }

    /// Stops into review. Never a send, and a note too short to be intentional
    /// is the only one that does not survive, exactly as `finish()` has it.
    func stopForReview(_ stop: ModulaVoiceNoteStop) {
        guard isRecording else { return }
        hold(finish(), stop: stop)
    }

    func hold(_ note: ModulaVoiceNote?, stop: ModulaVoiceNoteStop) {
        guard let note else { return }
        guard review == nil else {
            // Nothing may replace a note still waiting for a decision.
            try? FileManager.default.removeItem(at: note.fileURL)
            return
        }
        review = ModulaVoiceNoteReview(note: note, stop: stop)
    }

    /// Hands the held note to whoever asked for it, once.
    func takeReviewNote() -> ModulaVoiceNote? {
        defer { review = nil }
        return review?.note
    }

    func discardReviewNote() {
        if let review { try? FileManager.default.removeItem(at: review.note.fileURL) }
        review = nil
    }

    func dismissFailure() { failure = nil }

    private func tick() {
        guard let recorder, isRecording else { return }
        recorder.updateMeters()
        let power = recorder.averagePower(forChannel: 0)
        let level = CGFloat(max(0, min(1, (power + 50) / 50)))
        samples.append(level)
        levels = Array((levels + [level]).suffix(36))
        elapsed = Date().timeIntervalSince(startedAt)
        if Self.reachedLimit(elapsed: elapsed, limit: limit) { stopForReview(.limit) }
    }

    /// Stops and returns the note (nil when too short to be intentional).
    func finish() -> ModulaVoiceNote? {
        guard let recorder else { return nil }
        let duration = recorder.currentTime
        recorder.stop()
        cleanup()
        guard duration >= 0.6 else {
            try? FileManager.default.removeItem(at: recorder.url)
            return nil
        }
        return ModulaVoiceNote(fileURL: recorder.url, durationMs: Int(duration * 1000), waveform: Self.downsample(samples, to: 48))
    }

    func cancel() {
        guard let recorder else { return }
        recorder.stop()
        recorder.deleteRecording()
        cleanup()
    }

    private func cleanup() {
        timer?.invalidate()
        timer = nil
        recorder = nil
        isRecording = false
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        deactivateSession()
    }

    private func deactivateSession() {
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    static func downsample(_ values: [CGFloat], to count: Int) -> [Int] {
        guard !values.isEmpty else { return [] }
        let bucket = max(1, values.count / count)
        return stride(from: 0, to: values.count, by: bucket).prefix(count).map { start in
            let slice = values[start..<min(start + bucket, values.count)]
            return Int((slice.max() ?? 0) * 100)
        }
    }
}

/// Find 382: recording as a persistent layer, over the one real recording
/// flow that exists (hands-free chat voice notes). Nothing new records:
/// the composer hands its own live recorder here only when the person
/// explicitly chose "keep recording if I browse elsewhere", named the
/// destination, and then left. The five-minute limit, the interruption
/// stop and the background stop are the recorder's own and unchanged, so
/// this never records in the background, never transcribes, and the note
/// stays the same temporary file until it is sent or discarded.
enum ModulaRecordingIdentity {
    /// Account plus acting identity. No account, no kept recording.
    static func key(accountId: String?, actingActorId: String?) -> String? {
        let account = accountId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !account.isEmpty else { return nil }
        return account + "|" + (actingActorId ?? "")
    }
}

@MainActor
final class ModulaRecordingLayer: ObservableObject {
    static let shared = ModulaRecordingLayer()

    struct Session {
        let recorder: ModulaVoiceRecorder
        /// Shown unmissably in the pill, so a note can never be sent to a
        /// chat the person has forgotten about.
        let destination: String
        let identityKey: String
        let onUse: (ModulaVoiceNote) -> Void
    }

    @Published private(set) var session: Session?

    init() {}

    /// A live microphone cannot be conjured in a test, so the states a kept
    /// note lands in (held review, emptied recorder) are installed directly.
    /// Production has exactly one way in: adopt(), live and named.
    init(sessionForTesting session: Session) { self.session = session }

    /// One microphone: while a kept note is actually recording, dictation
    /// everywhere refuses too, not just other voice-note recorders. A note
    /// held in review has released the microphone, so it does not block.
    var isKeptRecordingRunning: Bool { session?.recorder.isRecording == true }

    @discardableResult
    func adopt(recorder: ModulaVoiceRecorder, destination: String, identityKey: String,
               onUse: @escaping (ModulaVoiceNote) -> Void) -> Bool {
        let destination = destination.trimmingCharacters(in: .whitespacesAndNewlines)
        guard session == nil, recorder.isRecording, !destination.isEmpty, !identityKey.isEmpty else { return false }
        session = Session(recorder: recorder, destination: destination, identityKey: identityKey, onUse: onUse)
        return true
    }

    /// Send is the recorder's own finish or held review note, once. The
    /// session clears first, so a double tap cannot send twice. The
    /// identity is revalidated here, at the moment of sending, not trusted
    /// from view lifecycle: this singleton can outlive a shell host that
    /// was dismantled and recreated across a sign-out or account switch,
    /// and a note recorded by one identity must be destroyed, never sent
    /// through the old destination closure under another.
    func send(currentIdentityKey: String?) {
        guard let session else { return }
        guard session.identityKey == currentIdentityKey else {
            discard()
            return
        }
        self.session = nil
        let note = session.recorder.isRecording ? session.recorder.finish() : session.recorder.takeReviewNote()
        if let note { session.onUse(note) }
    }

    func discard() {
        guard let session else { return }
        self.session = nil
        if session.recorder.isRecording { session.recorder.cancel() }
        session.recorder.discardReviewNote()
    }

    /// Signing out or switching account or acting identity destroys the
    /// note rather than carrying one identity's audio into another.
    func identityChanged(to currentKey: String?) {
        guard let session, session.identityKey != currentKey else { return }
        discard()
    }

    /// The composer that lent the recorder may come back and send or
    /// discard it there; a recorder with nothing left is not a session.
    func pruneStale() {
        guard let session, !session.recorder.isRecording, session.recorder.review == nil else { return }
        self.session = nil
    }
}

/// The shell host: above every screen, clear of the resting chrome, and
/// absent (not merely hidden) when nothing is recording.
struct ModulaRecordingLayerHost: View {
    @ObservedObject private var layer = ModulaRecordingLayer.shared
    @Environment(AppEnvironment.self) private var app
    @Environment(\.shellChromeMetrics) private var chromeMetrics

    private var identityKey: String? {
        ModulaRecordingIdentity.key(accountId: app.auth.account?.accountId,
                                    actingActorId: app.actingActor.actingActorId)
    }

    var body: some View {
        Group {
            if let session = layer.session {
                ModulaRecordingLayerPill(recorder: session.recorder, destination: session.destination,
                                         // identityKey is computed from the live app
                                         // environment when tapped, not when rendered.
                                         send: { layer.send(currentIdentityKey: identityKey) },
                                         discard: { layer.discard() },
                                         pruneStale: { layer.pruneStale() })
                    .padding(.horizontal, ModulaSpacing.md)
                    .padding(.bottom, chromeMetrics.reservedBottomHeight + ModulaSpacing.xs)
            }
        }
        // initial: true, because this host may be created after the switch
        // that should have purged the singleton (shell dismantled and
        // rebuilt in the same update). Send revalidates regardless.
        .onChange(of: identityKey, initial: true) { _, key in layer.identityChanged(to: key) }
    }
}

/// Unmissable by design: a red recording dot that never skins away, the
/// word Recording, the destination, the elapsed time, and visible Send
/// and Discard controls (no gesture-only way out). A note the recorder
/// stopped by itself says why and waits for the same decision.
private struct ModulaRecordingLayerPill: View {
    @ObservedObject var recorder: ModulaVoiceRecorder
    let destination: String
    let send: () -> Void
    let discard: () -> Void
    let pruneStale: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var confirmsDiscard = false

    var body: some View {
        VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
            HStack(spacing: 10) {
                if recorder.isRecording {
                    Circle().fill(Color.red).frame(width: 10, height: 10)
                        .opacity(reduceMotion ? 1 : (Int(recorder.elapsed * 2) % 2 == 0 ? 1 : 0.4))
                        .accessibilityHidden(true)
                } else {
                    Image(systemName: "mic.fill").foregroundStyle(.red).accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 0) {
                    Text(recorder.isRecording ? "Recording for \(destination)" : "Voice note for \(destination)")
                        .font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(recorder.isRecording
                         ? Duration.seconds(recorder.elapsed).formatted(.time(pattern: .minuteSecond)) + " · microphone on · stops at five minutes"
                         : recorder.review?.stop.message ?? "")
                        .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer(minLength: 0)
                Button("Discard", role: .destructive) { confirmsDiscard = true }
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: ModulaLayout.minimumTouch)
                Button("Send") { send() }
                    .font(.subheadline.weight(.bold))
                    .frame(minHeight: ModulaLayout.minimumTouch)
                    .accessibilityLabel("Send voice note to \(destination)")
                    .accessibilityIdentifier("recording.layer.send")
            }
            if recorder.isRecording {
                ModulaWaveformView(levels: recorder.levels, tint: .red).frame(height: 22)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, ModulaSpacing.xs)
        .frame(maxWidth: 560)
        .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.panel, style: .continuous), interactive: false)
        .overlay {
            RoundedRectangle(cornerRadius: ModulaRadius.panel, style: .continuous)
                .strokeBorder(Color.red.opacity(0.55), lineWidth: 1.5)
                .allowsHitTesting(false)
        }
        .confirmationDialog("Discard this voice note?", isPresented: $confirmsDiscard, titleVisibility: .visible) {
            Button("Discard voice note", role: .destructive) { discard() }
            Button("Keep recording", role: .cancel) {}
        } message: {
            Text("It has not been sent to \(destination), and the audio on this iPhone is deleted.")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("recording.layer")
        // Both halves of the recorder state: a note that stops by itself
        // into review and is then sent or discarded in a preserved
        // composer changes only the review, and the empty pill must not
        // linger blocking every other recorder. initial: true catches a
        // session emptied while no host was on screen.
        .onChange(of: recorder.isRecording, initial: true) { _, _ in pruneStale() }
        .onChange(of: recorder.review) { _, _ in pruneStale() }
    }
}

/// I09: what a stopped recording and a refused microphone look like, in one
/// place for both recorders (the composer and the creation studio). Renders
/// nothing when there is nothing to decide, so hosts can leave it in place.
/// Playback and scrubbing belong to the composer-strip design, not this fix:
/// the note is kept, named and decidable here.
struct ModulaVoiceRecorderStrip: View {
    @ObservedObject var recorder: ModulaVoiceRecorder
    /// "Send" in a chat, "Add" where the note becomes an attachment.
    var useTitle: String
    var onUse: (ModulaVoiceNote) -> Void

    var body: some View {
        if let review = recorder.review {
            VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
                HStack(spacing: 10) {
                    Image(systemName: "mic.fill").foregroundStyle(.secondary)
                    Text(Duration.milliseconds(review.note.durationMs).formatted(.time(pattern: .minuteSecond)))
                        .font(.subheadline.monospacedDigit().weight(.semibold))
                    ModulaWaveformView(levels: review.note.waveform.map { CGFloat($0) / 100 }, tint: .primary)
                        .frame(height: 26)
                }
                Text(review.stop.message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack(spacing: ModulaSpacing.sm) {
                    Button(useTitle) {
                        if let note = recorder.takeReviewNote() { onUse(note) }
                    }
                    .frame(minHeight: ModulaLayout.minimumTouch)
                    Button("Discard", role: .destructive) { recorder.discardReviewNote() }
                        .frame(minHeight: ModulaLayout.minimumTouch)
                    Spacer(minLength: 0)
                }
                .font(.subheadline.weight(.semibold))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, ModulaSpacing.xs)
            .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.panel, style: .continuous), interactive: false)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("composer.voice.review")
        } else if let failure = recorder.failure {
            HStack(spacing: ModulaSpacing.xs) {
                Image(systemName: "mic.slash").foregroundStyle(.secondary)
                Text(failure.message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if failure == .permissionDenied {
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                    .font(.caption.weight(.semibold))
                    .frame(minHeight: ModulaLayout.minimumTouch)
                }
                Button {
                    recorder.dismissFailure()
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.semibold))
                        .frame(width: ModulaLayout.minimumTouch, height: ModulaLayout.minimumTouch)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss")
            }
            .padding(.horizontal, 14)
            .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.panel, style: .continuous), interactive: false)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("composer.voice.failure")
        }
    }
}

/// Live recording strip shown in place of the text field.
struct ModulaRecordingPill: View {
    @ObservedObject var recorder: ModulaVoiceRecorder
    var cancelProgress: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 10) {
            Circle().fill(Color.primary).frame(width: 8, height: 8)
                .opacity(reduceMotion ? 1 : (Int(recorder.elapsed * 2) % 2 == 0 ? 1 : 0.35))
                .animation(.easeInOut(duration: 0.4), value: Int(recorder.elapsed * 2))
            Text(Duration.seconds(recorder.elapsed).formatted(.time(pattern: .minuteSecond)))
                .font(.subheadline.monospacedDigit().weight(.semibold))
            ModulaWaveformView(levels: recorder.levels, tint: .primary)
                .frame(height: 26)
            // Drops to an icon-only hint when the bar is narrow instead of overlapping the timer.
            ViewThatFits(in: .horizontal) {
                Label("Slide to cancel", systemImage: "chevron.left").labelStyle(.titleAndIcon).fixedSize()
                Image(systemName: "chevron.left.2").accessibilityLabel("Slide to cancel")
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .opacity(Double(1 - cancelProgress))
            .offset(x: -cancelProgress * 30)
            .layoutPriority(-1)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 44)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Recording voice note")
        .accessibilityIdentifier("composer.recording")
    }
}

struct ModulaWaveformView: View {
    var levels: [CGFloat]
    var tint: Color = .accentColor
    var progress: CGFloat? = nil

    /// Round 17 speed: one Canvas draw pass instead of a GeometryReader + HStack of 32–64 Capsule views.
    /// Voice notes republish `progress` 20×/s while playing, so every tick used to diff and lay out every bar.
    var body: some View {
        Canvas { context, size in
            for bar in ModulaWaveformLayout.bars(levels: levels, progress: progress, size: size) {
                context.fill(Path(roundedRect: bar.rect, cornerRadius: bar.rect.width / 2),
                             with: .color(tint.opacity(bar.opacity)))
            }
        }
        .accessibilityHidden(true)
    }
}

/// Pure bar geometry for `ModulaWaveformView` (testable; same spacing and sizing as the old HStack).
enum ModulaWaveformLayout {
    struct Bar: Equatable { var rect: CGRect; var opacity: Double }

    static func bars(levels: [CGFloat], progress: CGFloat?, size: CGSize, spacing: CGFloat = ModulaSpacing.hairline) -> [Bar] {
        guard !levels.isEmpty, size.width > 0, size.height > 0 else { return [] }
        let count = levels.count
        let barWidth = max(2, size.width / CGFloat(count) - 2)
        var result: [Bar] = []
        result.reserveCapacity(count)
        for (index, level) in levels.enumerated() {
            let x = CGFloat(index) * (barWidth + spacing)
            if x >= size.width { break }
            let height = min(size.height, max(3, size.height * max(0, level)))
            let opacity: Double
            if let progress {
                opacity = CGFloat(index) / CGFloat(count) <= progress ? 1 : 0.35
            } else {
                opacity = 0.9
            }
            result.append(Bar(rect: CGRect(x: x, y: (size.height - height) / 2, width: barWidth, height: height), opacity: opacity))
        }
        return result
    }
}

// MARK: - Formatting

enum ModulaTextFormat: String, CaseIterable, Identifiable {
    case bold, italic, code, spoiler, link
    var id: String { rawValue }
    var systemImage: String {
        switch self {
        case .bold: "bold"
        case .italic: "italic"
        case .code: "chevron.left.forwardslash.chevron.right"
        case .spoiler: "eye.slash"
        case .link: "link"
        }
    }
    var title: String { rawValue.capitalized }
    var markers: (String, String) {
        switch self {
        case .bold: ("**", "**")
        case .italic: ("_", "_")
        case .code: ("`", "`")
        case .spoiler: ("||", "||")
        case .link: ("[", "](https://)")
        }
    }

    /// Wraps the last word (or inserts an empty pair) — the composer has no selection API.
    static func apply(_ format: ModulaTextFormat, to text: String) -> String {
        let (open, close) = format.markers
        guard let last = text.last, !last.isWhitespace else { return text + open + close }
        let words = text.split(separator: " ", omittingEmptySubsequences: false)
        guard let word = words.last, !word.isEmpty else { return text + open + close }
        let prefix = text.dropLast(word.count)
        return prefix + open + word + close
    }
}

struct ModulaFormattingBar: View {
    var onFormat: (ModulaTextFormat) -> Void
    var onTranslate: (() -> Void)?

    var body: some View {
        HStack(spacing: ModulaSpacing.xxs) {
            ForEach(ModulaTextFormat.allCases) { format in
                Button { onFormat(format); HapticEngine.shared.play(.selection) } label: {
                    Image(systemName: format.systemImage).font(.subheadline.weight(.semibold)).frame(width: 40, height: 34)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(format.title)
                .accessibilityIdentifier("composer.format.\(format.rawValue)")
            }
            Spacer(minLength: 0)
            if let onTranslate {
                Button(action: onTranslate) {
                    Label("Translate", systemImage: "translate").font(.caption.weight(.semibold)).padding(.horizontal, 10).frame(height: 34)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("composer.translate")
            }
        }
        .padding(.horizontal, 6)
        .modulaGlass(in: Capsule(), interactive: false)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("composer.formatting")
    }
}

// MARK: - Rich comment text (markdown + spoilers + Modula links)

enum ModulaRichText {
    /// **bold**, _italic_, `code`, [links](url), ||spoilers|| (hidden until revealed), plus @mentions/#tags/URLs.
    static func attributed(_ text: String, revealSpoilers: Bool) -> AttributedString {
        ModulaMarkup.render(text, revealSpoilers: revealSpoilers)
    }

    /// Visible text with every markup marker removed and no styling.
    /// Use for titles, share text, accessibility labels and other String-only
    /// surfaces that cannot render attributed text. Find 253a: hidden
    /// spoiler/details content is replaced by one fixed placeholder, not
    /// merely unstyled, so this can never carry the hidden characters.
    static func plainText(_ text: String) -> String {
        // Visible sticker tokens are said in plain language first:
        // comments and chats carry {{sticker:...}} in their stored
        // text, and every String-only surface reading that text --
        // comment quotes and reply excerpts, the pinned-chat bubble,
        // share and translation text, accessibility labels -- used to
        // show the raw token. Tokens inside a hidden run stay in the
        // source here and are redacted by the render below, so a
        // spoiler is never decoded on the way through.
        String(attributed(ModulaLocalSticker.replacingVisibleTokens(in: text),
                          revealSpoilers: false).characters)
    }

    /// Source text with hidden content replaced, visible markup kept, for
    /// truncation and link detection. See `ModulaMarkup.redactingHiddenContent`.
    static func redactingHiddenContent(in text: String) -> String {
        ModulaMarkup.redactingHiddenContent(in: text)
    }

    static func hasSpoiler(_ text: String) -> Bool { ModulaMarkup.hasHiddenContent(text) }
}

// MARK: - Find 607: select one word, or copy the whole body

/// Which long press owns which surface, and what a body is.
///
/// A post card's long press is its context menu (reactions, Share,
/// Copy text) and a message bubble's is its own menu (reply, react,
/// copy); the cards also carry live links, mentions, swipe and list
/// scrolling. Enabling SwiftUI text selection inline would put two
/// long-press recognisers on the same words, and on a post it would
/// also walk straight past the checked audience gate that Copy text
/// takes (`PostSharing.ifPublic`): a followers-only or private post
/// could be copied word by word without the server ever being asked.
/// So selection is an explicit mode, as messages already had it: the
/// menu offers Select text, and that sheet holds exactly one
/// selectable region -- the body alone -- beside an explicit Copy all.
/// No header, identity, timestamp, quote block, poll, caption or
/// chrome is inside that region, so neither a partial selection nor
/// Copy all can carry them.
enum ModulaSelectableBody {
    enum Surface: Equatable, Sendable {
        case postCard, messageBubble, explicitSelection
    }

    enum LongPressOwner: Equatable, Sendable {
        case postContextMenu, messageMenu, textSelection
    }

    /// One owner per surface, never two: this is the gesture-conflict
    /// rule the views follow, pinned in tests rather than discovered
    /// by a finger.
    static func longPressOwner(for surface: Surface) -> LongPressOwner {
        switch surface {
        case .postCard: .postContextMenu
        case .messageBubble: .messageMenu
        case .explicitSelection: .textSelection
        }
    }

    static func allowsInlineSelection(_ surface: Surface) -> Bool {
        longPressOwner(for: surface) == .textSelection
    }

    /// A post body as it reads: markup markers gone, an unrevealed
    /// spoiler or details run still its fixed placeholder (find 253a),
    /// nothing of the author, time, poll or quoted post. Callers pass
    /// the SERVER copy they have just checked, never a cached one.
    /// A markdown link contributes its visible words; Copy link and
    /// Open link remain the doors to its address.
    static func post(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let body = ModulaRichText.plainText(raw)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return body.isEmpty ? nil : body
    }

    /// A message body alone: the leading quote block is somebody
    /// else's words and stays out, visible sticker tokens read as
    /// [Sticker], and the sender's own words stay as written.
    static func message(_ raw: String) -> String {
        MessagePreviewText.humanText(MessageQuoteText.split(raw).body)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
