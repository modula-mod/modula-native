import AVFoundation
import SwiftUI

// MARK: - Voice notes

struct ModulaVoiceNote: Equatable, Sendable {
    var fileURL: URL
    var durationMs: Int
    /// 0…100 amplitude samples (≤ 64) for the waveform.
    var waveform: [Int]
}

/// Hold-to-record voice notes: AAC in a temporary file, live metering for the waveform.
@MainActor
final class ModulaVoiceRecorder: ObservableObject {
    @Published private(set) var isRecording = false
    @Published private(set) var levels: [CGFloat] = []
    @Published private(set) var elapsed: TimeInterval = 0
    @Published var permissionDenied = false
    private var recorder: AVAudioRecorder?
    private var timer: Timer?
    private var samples: [CGFloat] = []
    private var startedAt = Date()

    func start() async -> Bool {
        guard !isRecording else { return true }
        let granted = await AVAudioApplication.requestRecordPermission()
        guard granted else { permissionDenied = true; return false }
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
            guard recorder.record() else { return false }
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
            return true
        } catch {
            return false
        }
    }

    private func tick() {
        guard let recorder, isRecording else { return }
        recorder.updateMeters()
        let power = recorder.averagePower(forChannel: 0)
        let level = CGFloat(max(0, min(1, (power + 50) / 50)))
        samples.append(level)
        levels = Array((levels + [level]).suffix(36))
        elapsed = Date().timeIntervalSince(startedAt)
        if elapsed > 5 * 60 { _ = finish() }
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
    /// surfaces that cannot render attributed text.
    static func plainText(_ text: String) -> String {
        String(attributed(text, revealSpoilers: false).characters)
    }

    static func hasSpoiler(_ text: String) -> Bool { ModulaMarkup.hasHiddenContent(text) }
}
