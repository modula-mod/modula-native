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
    case permissionDenied, couldNotStart

    var message: String {
        switch self {
        case .permissionDenied: "Microphone is off for Modula, so voice notes can't record."
        case .couldNotStart: "Couldn't start recording. Nothing was recorded — try again."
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
        String(attributed(text, revealSpoilers: false).characters)
    }

    /// Source text with hidden content replaced, visible markup kept, for
    /// truncation and link detection. See `ModulaMarkup.redactingHiddenContent`.
    static func redactingHiddenContent(in text: String) -> String {
        ModulaMarkup.redactingHiddenContent(in: text)
    }

    static func hasSpoiler(_ text: String) -> Bool { ModulaMarkup.hasHiddenContent(text) }
}
