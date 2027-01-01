import AVFoundation
import PhotosUI
import Speech
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// Ships in Release behind NodusChatFeature; developer-only affordances stay behind
// NodusChatPresentation.developerWorkspace and the DEBUG-only Developer settings routes.

struct NodusComposerAttachment: Identifiable, Equatable {
    let id = UUID()
    var title: String
    var image: UIImage?
    var note: String?

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
}

enum NodusComposerPlugin: String, CaseIterable, Identifiable {
    case knowledge
    case memory
    case camera
    case photos
    case files
    case projects
    case folders

    var id: String { rawValue }

    var title: String {
        switch self {
        case .knowledge: "Knowledge"
        case .memory: "Memory"
        case .camera: "Camera"
        case .photos: "Photos"
        case .files: "Files"
        case .projects: "Projects"
        case .folders: "Folders"
        }
    }

    var subtitle: String {
        switch self {
        case .knowledge: "Collections stored on this iPhone"
        case .memory: "Confirmed memory, with swipe to archive"
        case .camera: "A picture for this chat, kept on this iPhone"
        case .photos: "Attach a photo. Nodus reads your words, not the picture"
        case .files: "A local file. Text notes can be included with the question"
        case .projects: "A local brief, folders, and the chats inside them"
        case .folders: "Group chats on this iPhone"
        }
    }

    var group: String {
        switch self {
        case .knowledge, .memory, .projects, .folders: "Library"
        default: "Capture"
        }
    }

    var symbol: String {
        switch self {
        case .knowledge: "books.vertical"
        case .memory: "memorychip"
        case .camera: "camera"
        case .photos: "photo"
        case .files: "doc"
        case .projects: "square.stack.3d.up"
        case .folders: "folder"
        }
    }
}

struct NodusPluginSheet: View {
    var query: Binding<String>
    var memoryOn: Bool
    var onSelect: (NodusComposerPlugin) -> Void

    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss

    private var matches: [NodusComposerPlugin] {
        let clean = query.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return NodusComposerPlugin.allCases.filter {
            clean.isEmpty || $0.title.lowercased().contains(clean) || $0.subtitle.lowercased().contains(clean)
        }
    }

    var body: some View {
        NavigationStack {
            List {
                if query.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    ForEach(["Library", "Capture"], id: \.self) { name in
                        Section(name) {
                            ForEach(NodusComposerPlugin.allCases.filter { $0.group == name }) { plugin in
                                pluginRow(plugin)
                            }
                        }
                    }
                } else if matches.isEmpty {
                    ContentUnavailableView.search(text: query.wrappedValue)
                } else {
                    Section("Results") {
                        ForEach(matches) { plugin in
                            pluginRow(plugin)
                        }
                    }
                }
            }
            .searchable(text: query, prompt: "Search what you can attach")
            .navigationTitle("Plugins")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { ModulaCloseButton(style: .toolbar) }
            }
        }
        .accessibilityIdentifier("nodus.chat.plugins")
    }

    private func pluginRow(_ plugin: NodusComposerPlugin) -> some View {
        Button {
            onSelect(plugin)
            dismiss()
        } label: {
            HStack(spacing: ModulaSpacing.sm) {
                NodusStudioGlyph(symbol: plugin.symbol)
                VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                    Text(plugin.title)
                    Text(plugin.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if isOn(plugin) {
                    Text("On")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(app.appearance.liveAccent)
                        .padding(.horizontal, ModulaSpacing.xs)
                        .padding(.vertical, ModulaSpacing.xxs)
                        .background(app.appearance.liveAccent.opacity(0.12), in: Capsule())
                }
            }
        }
        .accessibilityIdentifier("nodus.chat.plugin.\(plugin.rawValue)")
    }

    private func isOn(_ plugin: NodusComposerPlugin) -> Bool {
        plugin == .memory && memoryOn
    }
}

struct NodusThinkingRow: View {
    var text: String
    var stage: NodusReasoningStage?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 10) {
            NodusThinkingOrb(stage: stage, reduceMotion: reduceMotion)
            NodusThinkingCaption(text: text, reduceMotion: reduceMotion)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(text)
        .accessibilityIdentifier("nodus.chat.generating")
    }
}

struct NodusThinkingOrb: View {
    var stage: NodusReasoningStage?
    var reduceMotion: Bool
    var size: CGFloat = 42

    var body: some View {
        TimelineView(.animation(minimumInterval: reduceMotion ? 60 : 1.0 / 30.0, paused: reduceMotion)) { timeline in
            let time = reduceMotion ? 0.6 : timeline.date.timeIntervalSinceReferenceDate
            Canvas { context, canvasSize in
                let center = CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
                let radius = min(canvasSize.width, canvasSize.height) * 0.40 * breath(time)
                let count = 40
                for index in 0..<count {
                    let point = dot(index: index, count: count, time: time)
                    let depth = (point.z + 1) / 2
                    let dotSize = 1.15 + (depth * 1.7)
                    let origin = CGPoint(
                        x: center.x + CGFloat(point.x) * radius - dotSize / 2,
                        y: center.y + CGFloat(point.y) * radius - dotSize / 2
                    )
                    let rect = CGRect(x: origin.x, y: origin.y, width: dotSize, height: dotSize)
                    context.fill(
                        Path(ellipseIn: rect),
                        with: .color(Color.primary.opacity(0.18 + depth * 0.78 * highlight(point, time: time)))
                    )
                }
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private func breath(_ time: Double) -> CGFloat {
        switch motion {
        case .breathe: CGFloat(0.86 + (reduceMotion ? 0 : 0.14 * (sin(time * 1.6) + 1) / 2))
        default: 1
        }
    }

    private func highlight(_ point: SIMD3<Double>, time: Double) -> Double {
        switch motion {
        case .scan:
            let band = abs(point.x - sin(time * 1.7))
            return band < 0.18 ? 1 : 0.55
        case .weave:
            return 0.72 + 0.28 * sin(time * 2.2 + point.y * 4)
        default:
            return 1
        }
    }

    private var motion: Motion {
        switch stage {
        case .searchingKnowledge, .searchingWeb: .scan
        case .checkingMemory, .drafting: .weave
        case .finalizing: .breathe
        default: .orbit
        }
    }

    private enum Motion { case orbit, scan, weave, breathe }

    private func dot(index: Int, count: Int, time: Double) -> SIMD3<Double> {
        let seed = Double(index)
        let y = 1 - (seed / Double(count - 1)) * 2
        let ring = sqrt(max(0, 1 - y * y))
        let theta = seed * 2.399963
        let spun: Double
        switch motion {
        case .weave: spun = time * (index.isMultiple(of: 2) ? 0.85 : -0.55)
        case .breathe: spun = time * 0.35
        case .scan: spun = time * 0.45
        case .orbit: spun = time * 0.9
        }
        let point = SIMD3(ring * cos(theta), y, ring * sin(theta))
        let yaw = spun + (reduceMotion ? 0.4 : 0)
        let pitch = motion == .orbit ? 0.55 : 0.25
        let cy = cos(yaw), sy = sin(yaw)
        let x1 = point.x * cy - point.z * sy
        let z1 = point.x * sy + point.z * cy
        let cp = cos(pitch), sp = sin(pitch)
        return SIMD3(x1, point.y * cp - z1 * sp, point.y * sp + z1 * cp)
    }
}

private struct NodusThinkingCaption: View {
    var text: String
    var reduceMotion: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: reduceMotion ? 60 : 1.0 / 24.0, paused: reduceMotion)) { timeline in
            let phase = timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.6) / 1.6
            Text(text)
                .font(.footnote.weight(.medium))
                .foregroundStyle(.secondary)
                .overlay {
                    if !reduceMotion {
                        GeometryReader { proxy in
                            LinearGradient(
                                colors: [.clear, .white.opacity(0.85), .clear],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                            .frame(width: proxy.size.width * 0.45)
                            .offset(x: -proxy.size.width * 0.3 + (proxy.size.width * 1.3 * phase))
                            .blendMode(.sourceAtop)
                        }
                    }
                }
                .mask { Text(text).font(.footnote.weight(.medium)) }
        }
    }
}

struct NodusMessageReactions: View {
    var symbols: [String]
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        HStack(spacing: 6) {
            ForEach(symbols, id: \.self) { symbol in
                Image(systemName: symbol)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, ModulaSpacing.xs)
                    .padding(.vertical, 5)
                    .background(app.appearance.liveAccent.opacity(0.12), in: Capsule())
                    .transition(.scale(scale: 0.7).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.32, bounce: 0.35), value: symbols)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Reactions")
    }
}

enum NodusReaction: String, CaseIterable {
    case heart = "heart.fill"
    case up = "hand.thumbsup.fill"
    case down = "hand.thumbsdown.fill"
    case star = "star.fill"
    case idea = "lightbulb.fill"

    var title: String {
        switch self {
        case .heart: "Love"
        case .up: "Useful"
        case .down: "Not useful"
        case .star: "Star"
        case .idea: "Insight"
        }
    }
}

struct NodusInlineCamera: View {
    var onCapture: (UIImage) -> Void
    var onClose: () -> Void

    var body: some View {
        ModulaInlineCamera(modes: [.photo], idPrefix: "nodus.chat.camera", onPhoto: onCapture, onClose: onClose)
    }
}

@MainActor
final class NodusDictation: ObservableObject {
    @Published var isListening = false
    /// True from a start request until the microphone is actually listening
    /// or the permission chain ends. A tap during a permission prompt can
    /// therefore never start a second chain.
    @Published private(set) var isPending = false
    @Published var status: String?
    /// Find 436: the microphone's own level, 0...1, measured from the
    /// buffers already feeding on-device recognition. Zero whenever the
    /// microphone is off — a surface bound to it can never ripple over
    /// silence it invented.
    @Published private(set) var audioLevel: Double = 0
    private let recognizer = SFSpeechRecognizer()
    /// AVAudioSession activation/deactivation, touching inputNode and
    /// engine.start() are synchronous calls into CoreAudio. On the Simulator
    /// they blocked the caller for minutes (22 Dec: main thread stuck from
    /// 16:17:02 to 16:21:36 in session deactivation while the Simulator's
    /// audio device kept failing to start). They run off the main thread so
    /// the UI stays responsive.
    ///
    /// Each attempt gets its own serial queue and its own engine. With one
    /// shared queue, a retry queued behind an attempt stuck inside CoreAudio
    /// and never ran; with its own queue and engine a retry is independent,
    /// and a stale attempt only ever touches its own engine. Attempts whose
    /// audio work has not returned are counted and capped.
    /// One dictation attempt's microphone: its own serial queue and its own
    /// AVCaptureSession. Dictation does not use AVAudioEngine any more.
    /// On Andrei's iPhone (reports Modula-2026-12-22-111944 and -112043) the
    /// engine's tap block, created inside the MainActor start(), ran on
    /// AVFAudio's RealtimeMessenger queue and trapped in the Swift executor
    /// check (dispatch_assert_queue_fail). On the Simulator, engine.inputNode
    /// aborted in AURemoteIO::Initialize on an audio RPC timeout (17:24:40).
    /// Capture delivers CMSampleBuffers to a delegate that is not actor
    /// isolated, on a queue we own.
    private final class AudioAttempt: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
        let queue: DispatchQueue
        let session = AVCaptureSession()
        private let output = AVCaptureAudioDataOutput()
        private let lock = NSLock()
        private var request: SFSpeechAudioBufferRecognitionRequest?
        private var onLevel: (@Sendable (Double) -> Void)?
        private var onFailure: (@Sendable (String) -> Void)?
        private var observers: [NSObjectProtocol] = []
        /// Main-actor only: set when the attempt is abandoned (timeout,
        /// cancel, stop) so a late return cleans up instead of listening.
        var abandoned = false
        /// The generation that owns the audio session now, or 0 for none.
        static let sessionOwner = SessionOwner()
        init(generation: Int) {
            queue = DispatchQueue(label: "digital.modula.dictation.audio.\(generation)", qos: .userInitiated)
            super.init()
        }

        /// Runs on the attempt's queue. Returns nil when capturing,
        /// "nodevice" when there is no audio capture device, or a message
        /// when it could not start.
        func open(request: SFSpeechAudioBufferRecognitionRequest,
                  onLevel: @escaping @Sendable (Double) -> Void,
                  onFailure: @escaping @Sendable (String) -> Void) -> String? {
            guard let device = AVCaptureDevice.default(for: .audio) else { return "nodevice" }
            let audio = AVAudioSession.sharedInstance()
            do {
                try audio.setCategory(.record, mode: .measurement, options: .duckOthers)
                try audio.setActive(true, options: .notifyOthersOnDeactivation)
                let input = try AVCaptureDeviceInput(device: device)
                session.beginConfiguration()
                // Keep the category set above (record, measurement).
                session.automaticallyConfiguresApplicationAudioSession = false
                guard session.canAddInput(input) else {
                    session.commitConfiguration()
                    return "The microphone could not start"
                }
                session.addInput(input)
                guard session.canAddOutput(output) else {
                    session.commitConfiguration()
                    return "The microphone could not start"
                }
                session.addOutput(output)
                session.commitConfiguration()
            } catch {
                return "The microphone could not start"
            }
            lock.lock()
            self.request = request
            self.onLevel = onLevel
            self.onFailure = onFailure
            lock.unlock()
            output.setSampleBufferDelegate(self, queue: queue)
            observe()
            session.startRunning()
            guard session.isRunning else { return "The microphone could not start" }
            return nil
        }

        /// Runs on the attempt's queue. Stops delivering audio but leaves the
        /// audio session active, for finish(): the recogniser still owes a
        /// final result.
        func stopCapture() {
            output.setSampleBufferDelegate(nil, queue: nil)
            if session.isRunning { session.stopRunning() }
            lock.lock()
            request = nil
            onLevel = nil
            lock.unlock()
        }

        /// Runs on the attempt's queue.
        func close(deactivateSession: Bool, kept: Bool) {
            for o in observers { NotificationCenter.default.removeObserver(o) }
            observers.removeAll()
            output.setSampleBufferDelegate(nil, queue: nil)
            if session.isRunning { session.stopRunning() }
            lock.lock()
            request = nil
            onLevel = nil
            onFailure = nil
            lock.unlock()
            for input in session.inputs { session.removeInput(input) }
            for o in session.outputs { session.removeOutput(o) }
            // Hosts stop dictation on close whether or not it ever listened
            // (search does); that must never deactivate the shared session
            // out from under a voice note kept recording in the red pill.
            if deactivateSession, !kept, AudioAttempt.sessionOwner.current == 0 {
                try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
            }
        }

        private func observe() {
            let center = NotificationCenter.default
            observers.append(center.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil) { [weak self] note in
                let error = note.userInfo?[AVCaptureSessionErrorKey] as? NSError
                self?.fail("runtime error \(error?.code ?? 0)")
            })
            observers.append(center.addObserver(forName: AVCaptureSession.wasInterruptedNotification, object: session, queue: nil) { [weak self] _ in
                self?.fail("interrupted")
            })
            observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: nil) { [weak self] note in
                let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
                if raw == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue {
                    self?.fail("input route lost")
                }
            })
            observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: nil) { [weak self] note in
                let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
                if raw == AVAudioSession.InterruptionType.began.rawValue {
                    self?.fail("interrupted")
                }
            })
        }

        private func fail(_ why: String) {
            lock.lock()
            let handler = onFailure
            lock.unlock()
            handler?(why)
        }

        // Called on the attempt's queue, never on an actor.
        func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
            lock.lock()
            let request = self.request
            let onLevel = self.onLevel
            lock.unlock()
            guard let request else { return }
            request.appendAudioSampleBuffer(sampleBuffer)
            if let onLevel { onLevel(NodusDictation.level(of: sampleBuffer)) }
        }
    }
    final class SessionOwner: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        func set(_ v: Int) { lock.lock(); value = v; lock.unlock() }
        var current: Int { lock.lock(); defer { lock.unlock() }; return value }
    }
    private var audioAttempts: [Int: AudioAttempt] = [:]
    /// Attempts (live or abandoned) whose audio work has not returned yet.
    private var unfinishedAudioWork = 0
    private static let maxUnfinishedAudioWork = 3
    private static let microphoneStartTimeout: Duration = .seconds(8)
    static let startingStatus = "Starting the microphone…"
    static let startTimedOutStatus = "The microphone didn't start. Try again."
    private var startTimeoutTask: Task<Void, Never>?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    /// Per-session identity. Every start takes a fresh generation, and the
    /// authorisation, microphone and recognition callbacks all check that
    /// theirs is still the active one — so a chain superseded by a cancel,
    /// a panel close or a restart can neither start the microphone late,
    /// write an old transcript back, nor stop the session that replaced it.
    /// `stop()` clears the active generation first, before any teardown, so
    /// a callback already queued on the main queue is dropped too.
    private var nextGeneration = 0
    private var activeGeneration: Int?
    /// The microphone is off and audio has ended, but this generation's
    /// final result is still welcome — that is what keeps the last word of
    /// a hold-release instead of truncating it.
    private var isFinishing = false
    private var sessionStartingText: String?
    private var sessionApply: ((String) -> Void)?
    private var pendingCurrent: (() -> String)?
    private var pendingApply: ((String) -> Void)?
    private var pendingListeningStatus: String?
    private var listeningStatusText: String?

    static let defaultListeningStatus = "Listening on this iPhone — audio is not uploaded"
    static let keptRecordingStatus = "A voice note is recording in the red pill. Send or discard it before dictating."

    /// Find 382, one microphone: a voice note kept recording in the shell
    /// layer owns the microphone, so dictation refuses everywhere it lives
    /// (composers, search, Nodus; tap, hold and VoiceOver share this path)
    /// instead of fighting the note for the audio session.
    private let keptRecordingIsRunning: @MainActor () -> Bool
    /// The Speech Recognition permission request, answering whether it
    /// was authorised. Injected only so a test can hold the answer
    /// pending — the exact window in which a dismissed sheet or a
    /// withdrawn consent must still be able to cancel the session —
    /// without an iOS permission prompt. The real path is the default.
    private let requestSpeechAuthorization: (@escaping @Sendable (Bool) -> Void) -> Void

    init(keptRecordingIsRunning: @escaping @MainActor () -> Bool = { ModulaRecordingLayer.shared.isKeptRecordingRunning },
         requestSpeechAuthorization: @escaping (@escaping @Sendable (Bool) -> Void) -> Void = { handler in
             NodusDictation.defaultRequestSpeechAuthorization(handler)
         }) {
        self.keptRecordingIsRunning = keptRecordingIsRunning
        self.requestSpeechAuthorization = requestSpeechAuthorization
    }

    /// Runs outside MainActor so Swift 6 never synthesizes a MainActor
    /// executor check inside the background Speech authorization callback.
    nonisolated private static func defaultRequestSpeechAuthorization(
        _ handler: @escaping @Sendable (Bool) -> Void
    ) {
        SFSpeechRecognizer.requestAuthorization { status in
            handler(status == .authorized)
        }
    }

    /// Refusal must not go through stop(): its teardown deactivates the
    /// shared audio session, which is the very session the kept note is
    /// recording on. The microphone is not listening at either call site,
    /// so dropping the generation and any finishing task is enough, and
    /// the audio session is left exactly as the recorder set it.
    private func refuseWhileKeptRecording() {
        activeGeneration = nil
        isPending = false
        isFinishing = false
        audioLevel = 0
        sessionStartingText = nil
        sessionApply = nil
        pendingCurrent = nil
        pendingApply = nil
        pendingListeningStatus = nil
        task?.cancel()
        task = nil
        request = nil
        status = Self.keptRecordingStatus
    }

    func toggle(current: @escaping () -> String, apply: @escaping (String) -> Void,
                listeningStatus: String = NodusDictation.defaultListeningStatus) {
        if isListening {
            finish()
            return
        }
        // Pending is refused inside startListening, so a second tap while a
        // permission prompt is up does nothing rather than double-starting.
        startListening(current: current, apply: apply, listeningStatus: listeningStatus)
    }

    /// Tap and hold-to-talk share this one real path: Apple speech
    /// recognition with `requiresOnDeviceRecognition`, never a server
    /// fallback and never an invented transcript. Where on-device
    /// recognition is unavailable, voice input stays off and says so.
    /// Returns the session this start created, or nil when no session
    /// was started (one is already listening or pending, or a kept
    /// recording owns the microphone). A host that keeps the session
    /// can end exactly its own — pending included — and never an
    /// unrelated one it did not start.
    @discardableResult
    func startListening(current: @escaping () -> String, apply: @escaping (String) -> Void,
                        listeningStatus: String = NodusDictation.defaultListeningStatus) -> Int? {
        guard !isListening, !isPending else { return nil }
        guard !keptRecordingIsRunning() else {
            refuseWhileKeptRecording()
            return nil
        }
        // A still-finishing session is superseded outright: its generation
        // dies here, so its final result can never land in this session.
        stop()
        nextGeneration += 1
        let generation = nextGeneration
        activeGeneration = generation
        isPending = true
        pendingCurrent = current
        pendingApply = apply
        pendingListeningStatus = listeningStatus
        // Say so at once: the permission answer and the audio device can
        // both take time, and a silent pending state looked like a dead tap.
        status = Self.startingStatus
        requestSpeechAuthorization { [weak self] authorized in
            Task { @MainActor [weak self] in
                guard let self, self.activeGeneration == generation else { return }
                guard authorized else {
                    self.stop()
                    self.status = "Voice input stays off until Speech Recognition is allowed in iOS Settings"
                    return
                }
                guard let current = self.pendingCurrent,
                      let apply = self.pendingApply,
                      let listeningStatus = self.pendingListeningStatus else {
                    self.stop()
                    return
                }
                self.requestMicrophone(generation: generation, current: current,
                                       apply: apply, listeningStatus: listeningStatus)
            }
        }
        return generation
    }

    /// Whether `session` is still the live one — pending, listening or
    /// finishing its last word. A session superseded, stopped or never
    /// started here is not.
    func isSessionActive(_ session: Int?) -> Bool {
        guard let session else { return false }
        return activeGeneration == session
    }

    /// Ends exactly this session, whatever phase it is in: a pending
    /// permission chain is hard-stopped so its late answer can never
    /// open the microphone, a listening one finishes its last word,
    /// and one already finishing is left to land it (its microphone
    /// is already off). Any other session is untouched.
    func finishSession(_ session: Int?) {
        guard isSessionActive(session), !isFinishing else { return }
        finish()
    }

    /// Hard-stops exactly this session — consent withdrawn, so no
    /// final result may write afterwards either. Any other session
    /// is untouched.
    func stopSession(_ session: Int?) {
        guard isSessionActive(session) else { return }
        stop()
    }

    private func requestMicrophone(generation: Int, current: @escaping () -> String,
                                   apply: @escaping (String) -> Void,
                                   listeningStatus: String) {
        switch AVAudioApplication.shared.recordPermission {
        case .granted:
            start(generation: generation, current: current, apply: apply,
                  listeningStatus: listeningStatus)
        case .undetermined:
            // This class is MainActor-isolated and Task inherits that
            // isolation, so the callbacks never cross into a sendable
            // permission closure.
            Task {
                let granted = await AVAudioApplication.requestRecordPermission()
                guard activeGeneration == generation else { return }
                if granted {
                    start(generation: generation, current: current, apply: apply,
                          listeningStatus: listeningStatus)
                } else {
                    stop()
                    status = "Voice input stays off until the microphone is allowed in iOS Settings"
                }
            }
        default:
            stop()
            status = "Voice input stays off until the microphone is allowed in iOS Settings"
        }
    }

    /// Hard stop, immediately: the generation dies first, then the
    /// microphone, the task and the audio session. Nothing from this
    /// session can write afterwards. This is the panel-close and cancel
    /// path; a person finishing their own sentence gets `finish()`.
    func stop() {
        activeGeneration = nil
        AudioAttempt.sessionOwner.set(0)
        isPending = false
        isFinishing = false
        sessionStartingText = nil
        sessionApply = nil
        pendingCurrent = nil
        pendingApply = nil
        pendingListeningStatus = nil
        startTimeoutTask?.cancel()
        startTimeoutTask = nil
        if status == Self.startingStatus { status = nil }
        teardown()
    }

    /// The person ended the sentence (tap, or hold released in place). The
    /// microphone stops and audio ends at once, but the task and generation
    /// live just long enough for this session's final result — the last
    /// word — to land. A hold released before a permission answer is not
    /// listening yet, so it hard-stops and can never start afterwards.
    func finish() {
        guard isListening, let generation = activeGeneration else {
            stop()
            return
        }
        isListening = false
        isFinishing = true
        audioLevel = 0
        if let attempt = audioAttempts[generation] {
            attempt.queue.async {
                attempt.stopCapture()
            }
        }
        request?.endAudio()
        if status == listeningStatusText { status = nil }
        // If no final result or error ever arrives, do not hold the audio
        // session (or this generation) open.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self, activeGeneration == generation, isFinishing else { return }
            stop()
        }
    }

    /// Cancel discards everything heard in this session and puts the text
    /// back exactly as it was before listening started.
    func cancel() {
        let starting = sessionStartingText
        let apply = sessionApply
        stop()
        if let starting, let apply { apply(starting) }
    }

    private func teardown(deactivateSession: Bool = true) {
        let kept = keptRecordingIsRunning()
        // Every attempt still held is abandoned: its cleanup is queued on
        // its own queue, never awaited, so a stop() from the panel closing
        // returns at once even when the audio device is stuck.
        for (_, attempt) in audioAttempts {
            attempt.abandoned = true
            attempt.queue.async {
                attempt.close(deactivateSession: deactivateSession, kept: kept)
            }
        }
        audioAttempts.removeAll()
        request?.endAudio()
        task?.cancel()
        request = nil
        task = nil
        isListening = false
        audioLevel = 0
        if status == listeningStatusText { status = nil }
        listeningStatusText = nil
    }

    /// Started from a nonisolated function so Swift 6 never attaches
    /// MainActor isolation to Apple's background Speech callback block.
    nonisolated private static func startRecognitionTask(
        recognizer: SFSpeechRecognizer,
        request: SFSpeechAudioBufferRecognitionRequest,
        onEvent: @escaping @Sendable (_ spoken: String?, _ isFinal: Bool, _ failed: Bool) -> Void
    ) -> SFSpeechRecognitionTask {
        recognizer.recognitionTask(with: request) { result, error in
            onEvent(result?.bestTranscription.formattedString, result?.isFinal == true, error != nil)
        }
    }

    private func start(generation: Int, current: @escaping () -> String,
                       apply: @escaping (String) -> Void,
                       listeningStatus: String) {
        guard activeGeneration == generation else { return }
        // Revalidated after the permission chain, not only at the tap: a
        // note kept recording in the meantime still owns the microphone.
        guard !keptRecordingIsRunning() else {
            refuseWhileKeptRecording()
            return
        }
        guard let recognizer, recognizer.isAvailable else {
            stop()
            status = "Speech recognition is not available right now"
            return
        }
        guard recognizer.supportsOnDeviceRecognition else {
            stop()
            status = "On-device speech recognition is not available for this language on this iPhone, so voice input stays off rather than sending audio to a server"
            return
        }
        teardown(deactivateSession: false)
        guard unfinishedAudioWork < Self.maxUnfinishedAudioWork else {
            // Earlier attempts are still stuck inside CoreAudio; another
            // one would only add a blocked thread.
            stop()
            status = Self.startTimedOutStatus
            return
        }
        let attempt = AudioAttempt(generation: generation)
        audioAttempts[generation] = attempt
        AudioAttempt.sessionOwner.set(generation)
        unfinishedAudioWork += 1
        startTimeoutTask?.cancel()
        startTimeoutTask = Task { [weak self] in
            try? await Task.sleep(for: Self.microphoneStartTimeout)
            guard !Task.isCancelled, let self else { return }
            self.microphoneStartTimedOut(generation: generation)
        }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        self.request = request
        // Only the engine, the request and a level callback cross to the
        // audio queue; the closures stay on the main actor in pending*.
        pendingCurrent = current
        pendingApply = apply
        pendingListeningStatus = listeningStatus
        nonisolated(unsafe) let queuedRequest = request
        attempt.queue.async { [weak self] in
            var failure = attempt.open(request: queuedRequest, onLevel: { [weak self] level in
                Task { @MainActor [weak self] in
                    self?.noteAudioLevel(level, generation: generation)
                }
            }, onFailure: { [weak self] why in
                Task { @MainActor [weak self] in
                    self?.captureFailed(why, generation: generation)
                }
            })
            if failure == "nodevice" {
                // No audio capture device (the Simulator can have none):
                // say so plainly instead of starting capture.
                failure = "The microphone could not start"
            }
            Task { @MainActor [weak self] in
                self?.microphoneDidOpen(failure: failure, generation: generation)
            }
        }
    }

    /// The microphone did not open within the timeout. The attempt is
    /// dropped: its generation dies, so its late result is stale, and its
    /// cleanup waits on its own queue. The person sees a plain retry
    /// message, and the next tap starts a fresh attempt on a new queue.
    private func microphoneStartTimedOut(generation: Int) {
        guard activeGeneration == generation, isPending else { return }
        if let attempt = audioAttempts[generation] {
            attempt.abandoned = true
        }
        stop()
        status = Self.startTimedOutStatus
    }

    /// Closes one abandoned attempt's capture on that attempt's own queue.
    private func discardAudio(_ attempt: AudioAttempt, deactivateSession: Bool) {
        if deactivateSession { AudioAttempt.sessionOwner.set(0) }
        let kept = keptRecordingIsRunning()
        attempt.queue.async {
            attempt.close(deactivateSession: deactivateSession, kept: kept)
        }
    }

    /// Capture stopped by itself: a runtime error, an interruption, or the
    /// input route going away. Only the live attempt may report it.
    private func captureFailed(_ why: String, generation: Int) {
        guard activeGeneration == generation else { return }
        let wasActive = isListening || isPending
        stop()
        if wasActive {
            status = "Voice input stopped because the microphone was interrupted"
        }
    }

    /// Back on the main actor after the audio queue finished opening the
    /// microphone. A cancel, close or newer attempt while the audio device
    /// was busy makes this result stale: it is dropped whole, and the
    /// microphone it may have opened is closed again.
    private func microphoneDidOpen(failure: String?, generation: Int) {
        unfinishedAudioWork = max(0, unfinishedAudioWork - 1)
        if let attempt = audioAttempts[generation], attempt.abandoned || activeGeneration != generation {
            // Returned after a timeout, cancel or newer attempt. Close only
            // this attempt's own engine; deactivate the shared session only
            // if no newer attempt owns the microphone now.
            audioAttempts[generation] = nil
            discardAudio(attempt, deactivateSession: activeGeneration == nil)
            return
        }
        if audioAttempts[generation] == nil, activeGeneration != generation {
            // Abandoned earlier (teardown already queued this attempt's
            // cleanup on its own queue). Never touch a newer attempt.
            return
        }
        startTimeoutTask?.cancel()
        startTimeoutTask = nil
        guard activeGeneration == generation, isPending, let request = self.request,
              let current = pendingCurrent, let apply = pendingApply,
              let listeningStatus = pendingListeningStatus else {
            stop()
            return
        }
        if let failure {
            stop()
            status = failure
            return
        }
        guard !keptRecordingIsRunning() else {
            refuseWhileKeptRecording()
            teardown()
            return
        }
        guard let recognizer else {
            stop()
            status = "Speech recognition is not available right now"
            return
        }
        let starting = current()
        sessionStartingText = starting
        sessionApply = apply
        listeningStatusText = listeningStatus
        isPending = false
        isListening = true
        status = listeningStatus
        task = Self.startRecognitionTask(recognizer: recognizer, request: request) { [weak self] spoken, isFinal, failed in
            Task { @MainActor [weak self] in
                guard let self else { return }
                guard self.activeGeneration == generation,
                      self.isListening || self.isFinishing else { return }
                if let spoken, !spoken.isEmpty, let apply = self.sessionApply {
                    let base = self.sessionStartingText ?? ""
                    apply(base.isEmpty ? spoken : base + " " + spoken)
                }
                if failed {
                    let wasFinishing = self.isFinishing
                    self.stop()
                    if !wasFinishing {
                        self.status = "Voice input stopped because speech could not be recognised"
                    }
                } else if isFinal {
                    self.stop()
                }
            }
        }
    }

    /// Only the listening generation may move the meter, and only by a
    /// step worth redrawing for.
    private func noteAudioLevel(_ level: Double, generation: Int) {
        guard activeGeneration == generation, isListening else { return }
        if abs(level - audioLevel) > 0.015 || level == 0 { audioLevel = level }
    }

    /// A format a recording tap accepts: a real sample rate and at least
    /// one channel. Anything else aborts inside installTap.
    /// RMS level 0...1 of a capture sample buffer (16-bit integer or
    /// 32-bit float PCM). Unknown formats read as silence.
    nonisolated static func level(of sampleBuffer: CMSampleBuffer) -> Double {
        guard let format = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee else { return 0 }
        var block: CMBlockBuffer?
        var sizeNeeded = 0
        _ = CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer, bufferListSizeNeededOut: &sizeNeeded, bufferListOut: nil, bufferListSize: 0,
            blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, blockBufferOut: nil)
        guard sizeNeeded > 0 else { return 0 }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: sizeNeeded, alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        let list = raw.assumingMemoryBound(to: AudioBufferList.self)
        guard CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer, bufferListSizeNeededOut: nil, bufferListOut: list, bufferListSize: sizeNeeded,
            blockBufferAllocator: nil, blockBufferMemoryAllocator: nil,
            flags: kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment, blockBufferOut: &block) == noErr else { return 0 }
        var sum = 0.0
        var count = 0
        let isFloat = asbd.mFormatFlags & kAudioFormatFlagIsFloat != 0
        for buffer in UnsafeMutableAudioBufferListPointer(list) {
            guard let data = buffer.mData else { continue }
            if isFloat, asbd.mBitsPerChannel == 32 {
                let n = Int(buffer.mDataByteSize) / MemoryLayout<Float>.size
                let p = data.assumingMemoryBound(to: Float.self)
                for i in 0..<n { let v = Double(p[i]); sum += v * v }
                count += n
            } else if asbd.mBitsPerChannel == 16 {
                let n = Int(buffer.mDataByteSize) / MemoryLayout<Int16>.size
                let p = data.assumingMemoryBound(to: Int16.self)
                for i in 0..<n { let v = Double(p[i]) / 32768.0; sum += v * v }
                count += n
            }
        }
        guard count > 0 else { return 0 }
        return normalisedLevel(rms: (sum / Double(count)).squareRoot())
    }

    nonisolated static func isRecordable(_ format: AVAudioFormat) -> Bool {
        format.sampleRate > 0 && format.channelCount > 0
    }

    /// RMS of the first channel, mapped from a -50 dB floor so ordinary
    /// speech uses most of the range. No samples is silence, not a guess.
    nonisolated static func level(of buffer: AVAudioPCMBuffer) -> Double {
        guard let channel = buffer.floatChannelData?.pointee, buffer.frameLength > 0 else { return 0 }
        var sum = 0.0
        for index in 0..<Int(buffer.frameLength) {
            let sample = Double(channel[index])
            sum += sample * sample
        }
        return normalisedLevel(rms: (sum / Double(buffer.frameLength)).squareRoot())
    }

    nonisolated static func normalisedLevel(rms: Double) -> Double {
        guard rms > 0 else { return 0 }
        let decibels = 20 * log10(rms)
        return min(1, max(0, (decibels + 50) / 50))
    }
}

/// One voice-input control: tap to start/stop (the visible, accessible
/// route), or hold to talk and release to finish (an accelerator only).
/// The hold needs a deliberate 450 ms press, sliding away before it engages
/// abandons the press, and sliding away while holding cancels the
/// transcript — so a stray touch cannot quietly open the microphone.
/// VoiceOver gets a plain button whose default action is the tap.
struct ModulaVoiceInputControl: View {
    @ObservedObject var dictation: NodusDictation
    var idleLabel: String
    var listeningStatus: String = NodusDictation.defaultListeningStatus
    var identifier: String
    var current: () -> String
    var apply: (String) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pressActive = false
    @State private var pressInvalid = false
    @State private var holdEngaged = false
    @State private var holdTask: Task<Void, Never>?

    var body: some View {
        Image(systemName: dictation.isListening ? "mic.fill" : "mic")
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(dictation.isListening ? Color.red : Color.secondary)
            .symbolEffect(.variableColor.iterative, isActive: dictation.isListening && !ModulaEffectGate.reduceMotion(reduceMotion))
            .frame(width: 36, height: 44)
            .contentShape(Rectangle())
            .gesture(pressGesture)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(dictation.isListening ? "Stop voice input" : idleLabel)
            .accessibilityHint("Speech is recognised on this iPhone and audio is not uploaded. Tap to start or stop, or hold to talk and release to finish.")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { toggle() }
            .accessibilityIdentifier(identifier)
            .onDisappear { holdTask?.cancel() }
    }

    private func toggle() {
        dictation.toggle(current: current, apply: apply, listeningStatus: listeningStatus)
    }

    private var pressGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if !pressActive {
                    pressActive = true
                    pressInvalid = false
                    holdEngaged = false
                    if !dictation.isListening, !dictation.isPending {
                        holdTask = Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(450))
                            guard !Task.isCancelled, pressActive, !pressInvalid else { return }
                            holdEngaged = true
                            HapticEngine.shared.play(.selection)
                            dictation.startListening(current: current, apply: apply,
                                                     listeningStatus: listeningStatus)
                        }
                    }
                }
                if hypot(value.translation.width, value.translation.height) > 56 {
                    pressInvalid = true
                    if !holdEngaged { holdTask?.cancel() }
                }
            }
            .onEnded { _ in
                holdTask?.cancel()
                holdTask = nil
                defer { pressActive = false; pressInvalid = false; holdEngaged = false }
                if holdEngaged {
                    // Released in place keeps the words; slid away cancels them.
                    if pressInvalid { dictation.cancel() } else { dictation.finish() }
                    return
                }
                guard !pressInvalid else { return }
                toggle()
            }
    }
}

struct NodusPhotoThumb: View {
    var image: UIImage
    var title: String
    var open: Bool
    var namespace: Namespace.ID
    var geometryID: String
    var onOpen: () -> Void
    var onRemove: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drag: CGFloat = 0

    var body: some View {
        Button(action: onOpen) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: 86, height: 108)
                .clipShape(RoundedRectangle(cornerRadius: open ? 22 : 16, style: .continuous))
                .overlay(alignment: .bottomLeading) {
                    Text(title)
                        .font(.caption2.weight(.semibold))
                        .lineLimit(1)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .modulaGlass(in: Capsule(), interactive: false)
                        .padding(6)
                }
                .matchedGeometryEffect(id: geometryID, in: namespace, isSource: !open)
        }
        .buttonStyle(.plain)
        .opacity(open ? 0 : 1)
        .offset(x: drag)
        .gesture(
            DragGesture(minimumDistance: 12)
                .onChanged { value in
                    guard abs(value.translation.width) > abs(value.translation.height) else { return }
                    drag = value.translation.width
                }
                .onEnded { value in
                    if value.translation.width < -70 {
                        withAnimation(.spring(duration: 0.32, bounce: reduceMotion ? 0 : 0.2)) { onRemove() }
                    } else {
                        withAnimation(.spring(duration: 0.35, bounce: reduceMotion ? 0 : 0.25)) { drag = 0 }
                    }
                }
        )
        .accessibilityLabel("Photo preview, \(title)")
        .accessibilityHint("Opens a larger preview. Swipe left to remove.")
        .accessibilityIdentifier("nodus.chat.photo.thumb")
    }
}

struct NodusPhotoStage: View {
    var image: UIImage
    var title: String
    var namespace: Namespace.ID
    var geometryID: String
    var onClose: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var zoom: CGFloat = 1
    @State private var drag: CGSize = .zero

    var body: some View {
        VStack(spacing: ModulaSpacing.xs) {
            Image(uiImage: image)
                .resizable()
                .scaledToFill()
                .frame(maxWidth: .infinity)
                .frame(height: 240)
                .scaleEffect(zoom)
                .offset(drag)
                .clipShape(RoundedRectangle(cornerRadius: ModulaRadius.panel, style: .continuous))
                .matchedGeometryEffect(id: geometryID, in: namespace)
                .gesture(magnify)
                .simultaneousGesture(dismissDrag)
                .onTapGesture(count: 2) {
                    withAnimation(.spring(duration: 0.35, bounce: reduceMotion ? 0 : 0.2)) {
                        zoom = zoom > 1.05 ? 1 : 2
                    }
                }
                .accessibilityLabel("Expanded photo, \(title)")
                .accessibilityHint("Pinch or double-tap to zoom. Drag down to close.")
            HStack {
                Text("Kept on this iPhone")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                ModulaCloseButton(title: "Close preview", size: 28, action: onClose)
            }
        }
        .padding(ModulaSpacing.xs)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .accessibilityIdentifier("nodus.chat.photo.stage")
    }

    private var magnify: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                zoom = min(max(value.magnification, 1), 3)
            }
            .onEnded { _ in
                withAnimation(.spring(duration: 0.35, bounce: reduceMotion ? 0 : 0.18)) { zoom = 1 }
            }
    }

    private var dismissDrag: some Gesture {
        DragGesture(minimumDistance: 16)
            .onChanged { value in
                guard value.translation.height > 0, abs(value.translation.height) > abs(value.translation.width) else { return }
                drag = value.translation
            }
            .onEnded { value in
                if value.translation.height > 90 {
                    onClose()
                } else {
                    withAnimation(.spring(duration: 0.35, bounce: reduceMotion ? 0 : 0.22)) { drag = .zero }
                }
            }
    }
}

struct NodusMessageSwipe<Content: View>: View {
    var onReply: () -> Void
    var onFork: () -> Void
    var onLove: () -> Void
    @ViewBuilder var content: () -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var offset: CGFloat = 0
    @State private var burst = false

    var body: some View {
        ZStack {
            HStack {
                Image(systemName: "arrowshape.turn.up.left.fill")
                    .foregroundStyle(.tint)
                    .opacity(min(max(offset / 70, 0), 1))
                Spacer()
                Image(systemName: "arrow.triangle.branch")
                    .foregroundStyle(.tint)
                    .opacity(min(max(-offset / 70, 0), 1))
            }
            .padding(.horizontal, ModulaSpacing.xs)
            content()
                .offset(x: offset)
                .overlay {
                    if burst {
                        Image(systemName: "heart.fill")
                            .font(.title2)
                            .foregroundStyle(.pink)
                            .transition(.scale(scale: 0.4).combined(with: .opacity))
                    }
                }
        }
        .contentShape(Rectangle())
        .simultaneousGesture(swipe)
        .onTapGesture(count: 2) {
            onLove()
            guard !reduceMotion else { return }
            withAnimation(.spring(duration: 0.28, bounce: 0.45)) { burst = true }
            Task {
                try? await Task.sleep(for: .milliseconds(450))
                withAnimation(.easeOut(duration: 0.2)) { burst = false }
            }
        }
        .accessibilityHint("Swipe right to reply, swipe left to fork, double-tap to love.")
    }

    private var swipe: some Gesture {
        DragGesture(minimumDistance: 28)
            .onChanged { value in
                guard abs(value.translation.width) > abs(value.translation.height) else { return }
                offset = min(max(value.translation.width, -110), 110)
            }
            .onEnded { value in
                let width = value.translation.width
                if width > 72 { onReply() }
                else if width < -72 { onFork() }
                withAnimation(.spring(duration: 0.34, bounce: reduceMotion ? 0 : 0.28)) { offset = 0 }
            }
    }
}

struct NodusStudioGlyph: View {
    var symbol: String
    var size: CGFloat = 36
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        Image(systemName: symbol)
            .font(.body.weight(.semibold))
            .foregroundStyle(.primary)
            .frame(width: size, height: size)
            .background(app.appearance.liveAccent.opacity(0.14), in: Circle())
    }
}

struct NodusThinkBudgetPopover: View {
    var step: NodusThinkStep
    var onChange: (Int) -> Void
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                NodusStudioGlyph(symbol: "brain", size: 32)
                VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                    Text(step.title).font(.headline)
                    Text("Reply budget").font(.caption).foregroundStyle(.secondary)
                }
            }
            Text(step.detail)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Slider(
                value: Binding(
                    get: { Double(step.rawValue) },
                    set: { value in
                        let next = Int(value.rounded())
                        if next != step.rawValue { HapticEngine.shared.play(.selection) }
                        onChange(next)
                    }
                ),
                in: 1...5,
                step: 1
            )
            .tint(.primary)
            .accessibilityLabel("Reply budget")
            .accessibilityValue(step.detail)
            HStack {
                ForEach(NodusThinkStep.allCases, id: \.rawValue) { item in
                    Text(item.title)
                        .font(.caption2.weight(item == step ? .bold : .regular))
                        .foregroundStyle(item == step ? Color.primary : Color.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .padding(ModulaSpacing.md)
        .frame(width: 300)
        .accessibilityIdentifier("nodus.chat.think.slider")
    }
}

struct NodusModelSheet: View {
    var identity: NodusModelIdentity?
    var availability: IntelligenceAvailability
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        NavigationStack {
            List {
                if let identity {
                    Section {
                        VStack(alignment: .leading, spacing: ModulaSpacing.sm) {
                            HStack(spacing: ModulaSpacing.sm) {
                                NodusStudioGlyph(symbol: "brain", size: 52)
                                VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
                                    Text(identity.displayName).font(.title3.weight(.semibold))
                                    Text(identity.stage.displayName)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.orange)
                                        .padding(.horizontal, ModulaSpacing.xs)
                                        .padding(.vertical, ModulaSpacing.xxs)
                                        .background(.orange.opacity(0.12), in: Capsule())
                                }
                            }
                            Text(availability.displayName)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 6)
                    }
                    Section("Bundle") {
                        LabeledContent("Base", value: identity.baseModel)
                        LabeledContent("Revision", value: identity.baseRevision)
                        LabeledContent("Quantization", value: identity.quantization)
                        LabeledContent("Runtime", value: identity.runtimeFormat)
                        LabeledContent("Provider", value: NodusIntelligenceProvider.providerID)
                    }
                    Section {
                        Label("Runs on this iPhone", systemImage: "iphone")
                            .foregroundStyle(.primary)
                        Text("Nodus uses this bundle only. If it is missing, the chat does not switch to another model.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    ContentUnavailableView(
                        "Nodus model not installed",
                        systemImage: "brain.head.profile",
                        description: Text("A verified experimental bundle was not found. Chats, Knowledge, and Memory remain on this iPhone.")
                    )
                }
            }
            .navigationTitle("Models")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { ModulaCloseButton(style: .toolbar) } }
            .accessibilityIdentifier("nodus.chat.models")
        }
    }
}

struct NodusSystemInfoSheet: View {
    var chats: Int
    var projects: Int
    var folders: Int
    var prompts: Int
    var personas: Int
    var skills: Int

    private let columns = [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)]

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LazyVGrid(columns: columns, spacing: 10) {
                        stat("Chats", chats, "bubble.left.and.bubble.right")
                        stat("Projects", projects, "square.stack.3d.up")
                        stat("Folders", folders, "folder")
                        stat("Prompts", prompts, "text.quote")
                        stat("Personas", personas, "person")
                        stat("Skills", skills, "wand.and.stars")
                    }
                    .padding(.vertical, ModulaSpacing.xxs)
                }
                Section("This iPhone") {
                    LabeledContent("System", value: UIDevice.current.systemName + " " + UIDevice.current.systemVersion)
                    LabeledContent("Device", value: UIDevice.current.model)
                }
                Section {
                    Text("Counts of what is stored on this iPhone. The model itself is under Models.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("System Info")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { ModulaCloseButton(style: .toolbar) } }
            .accessibilityIdentifier("nodus.chat.system-info")
        }
    }

    private func stat(_ title: String, _ value: Int, _ symbol: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: symbol).foregroundStyle(.tint)
            Text("\(value)").font(.title2.weight(.semibold))
            Text(title).font(.caption).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(ModulaSpacing.sm)
        .background(TintShapeStyle().opacity(0.08), in: RoundedRectangle(cornerRadius: ModulaRadius.medium, style: .continuous))
    }
}

struct NodusConnectorsSheet: View {
    @Environment(AppEnvironment.self) private var app
    @Bindable var model: NodusChatViewModel
    var draftCount: Int
    var onLibrary: () -> Void
    var onKnowledge: () -> Void
    var onMemory: () -> Void
    @State private var collectionNames: [String] = []

    var body: some View {
        NavigationStack {
            List {
                Section {
                    statusRow("Project", symbol: "square.stack.3d.up", value: projectName, action: onLibrary)
                    statusRow("Folder", symbol: "folder", value: folderName, action: onLibrary)
                    statusRow("Knowledge", symbol: "books.vertical", value: knowledgeValue, action: onKnowledge)
                    statusRow("Memory", symbol: "memorychip", value: model.activeConversation?.memoryEnabled == true ? "On for this chat" : "Off for this chat", action: onMemory)
                    LabeledContent("In the composer", value: draftCount == 0 ? "Nothing attached" : "\(draftCount)")
                } header: {
                    Text("Attached to this chat")
                } footer: {
                    Text("Project, folder, knowledge, and memory for this chat. Search is in Chat Settings. How it looks is in Customise. Persona and skills have their own pages.")
                }
            }
            .navigationTitle("Attached")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { ModulaCloseButton(style: .toolbar) } }
            .task { await loadCollections() }
            .accessibilityIdentifier("nodus.chat.connectors")
        }
    }

    private var projectName: String {
        model.activeConversation.flatMap { model.library.project(for: $0.id)?.name } ?? "None"
    }

    private var folderName: String {
        model.activeConversation.flatMap { model.library.folder(for: $0.id)?.name } ?? "None"
    }

    private var knowledgeValue: String {
        if collectionNames.isEmpty { return "None" }
        return collectionNames.joined(separator: ", ")
    }

    private func loadCollections() async {
        let ids = model.activeConversation?.attachedKnowledgeCollectionIDs ?? []
        let collections = await app.nodusKnowledgeStore.collections()
        collectionNames = collections.filter { ids.contains($0.id) }.map(\.name)
    }

    private func statusRow(_ title: String, symbol: String, value: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: ModulaSpacing.sm) {
                NodusStudioGlyph(symbol: symbol)
                VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                    Text(title).foregroundStyle(.primary)
                    Text(value).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
        }
    }
}

enum NodusMarketCategory: String, CaseIterable, Identifiable, Hashable {
    case writing, thinking, research, planning

    var id: String { rawValue }

    var title: String {
        switch self {
        case .writing: "Writing"
        case .thinking: "Thinking"
        case .research: "Research"
        case .planning: "Planning"
        }
    }

    var symbol: String {
        switch self {
        case .writing: "pencil.line"
        case .thinking: "brain"
        case .research: "text.magnifyingglass"
        case .planning: "checklist"
        }
    }
}

struct NodusMarketPrompt: Identifiable, Hashable {
    let id: String
    let title: String
    let summary: String
    let body: String
    let symbol: String
    let category: NodusMarketCategory
    let featured: Bool
}

enum NodusMarketCatalog {
    static let prompts: [NodusMarketPrompt] = [
        NodusMarketPrompt(id: "rewrite", title: "Rewrite clearly", summary: "Shorter and clearer, without new facts.", body: "Rewrite the following so it is shorter and clearer, without adding facts:\n", symbol: "pencil.line", category: .writing, featured: true),
        NodusMarketPrompt(id: "shorter", title: "Make it shorter", summary: "Keep the meaning and cut the rest.", body: "Make the following shorter. Keep the meaning and do not add facts:\n", symbol: "arrow.down.right.and.arrow.up.left", category: .writing, featured: false),
        NodusMarketPrompt(id: "plain", title: "Plain words", summary: "Say it so it can be read once.", body: "Rewrite the following in plain words. Do not add facts:\n", symbol: "textformat", category: .writing, featured: false),
        NodusMarketPrompt(id: "questions", title: "Open questions", summary: "List what is still unanswered.", body: "List the open questions in the following. Do not answer them:\n", symbol: "questionmark.bubble", category: .thinking, featured: true),
        NodusMarketPrompt(id: "assumptions", title: "Name assumptions", summary: "Separate what is stated from what is assumed.", body: "List the assumptions in the following. Mark anything that is not actually stated:\n", symbol: "lightbulb", category: .thinking, featured: false),
        NodusMarketPrompt(id: "options", title: "Two options", summary: "Set out two ways forward and the tradeoff.", body: "Give two options for the following. For each, name the tradeoff. Do not invent facts:\n", symbol: "arrow.triangle.branch", category: .thinking, featured: false),
        NodusMarketPrompt(id: "summarise", title: "Summarise", summary: "A few sentences, staying with the text.", body: "Summarise the following in a few sentences. Stay with what is written:\n", symbol: "text.alignleft", category: .research, featured: true),
        NodusMarketPrompt(id: "sources", title: "What needs a source", summary: "Point at claims that are not supported here.", body: "Read the following and list claims that would need a source. Do not look anything up:\n", symbol: "quote.opening", category: .research, featured: false),
        NodusMarketPrompt(id: "terms", title: "Terms", summary: "Pull the words that need a definition.", body: "List the specialised terms in the following and define each one from the text only:\n", symbol: "character.book.closed", category: .research, featured: false),
        NodusMarketPrompt(id: "checklist", title: "Checklist", summary: "Turn the text into steps you can do.", body: "Turn the following into a checklist:\n", symbol: "checklist", category: .planning, featured: true),
        NodusMarketPrompt(id: "next", title: "Next three actions", summary: "The next concrete things, in order.", body: "From the following, list the next three actions in order. Skip anything already done:\n", symbol: "list.number", category: .planning, featured: false),
        NodusMarketPrompt(id: "notes", title: "Notes outline", summary: "Headings and bullets, nothing extra.", body: "Turn the following into notes with short headings and bullets. Do not add facts:\n", symbol: "note.text", category: .planning, featured: false)
    ]

    static var featured: [NodusMarketPrompt] { prompts.filter(\.featured) }
}

struct NodusMarketplaceSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AppEnvironment.self) private var app
    @Bindable var model: NodusChatViewModel
    @State private var query = ""
    @State private var category: NodusMarketCategory?
    @State private var selected: NodusMarketPrompt?

    var body: some View {
        NavigationStack {
            List {
                if queryTrimmed.isEmpty {
                    Section {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: ModulaSpacing.sm) {
                                ForEach(NodusMarketCatalog.featured) { prompt in
                                    featuredCard(prompt)
                                }
                            }
                            .padding(.vertical, ModulaSpacing.xxs)
                        }
                        .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                    } header: {
                        Text("Featured")
                    } footer: {
                        Text("Included with Modula. Adding a prompt stores a copy on this iPhone. Nothing is downloaded.")
                    }
                }
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: ModulaSpacing.xs) {
                            categoryChip(nil, title: "All")
                            ForEach(NodusMarketCategory.allCases) { item in
                                categoryChip(item, title: item.title)
                            }
                        }
                    }
                    .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
                }
                Section {
                    if filtered.isEmpty {
                        ContentUnavailableView.search(text: query)
                    }
                    ForEach(filtered) { prompt in
                        marketRow(prompt)
                    }
                } header: {
                    HStack {
                        Text(category?.title ?? "All prompts")
                        Spacer()
                        if let category {
                            Button("Add \(category.title)") { add(NodusMarketCatalog.prompts.filter { $0.category == category }) }
                                .font(.caption.weight(.semibold))
                        }
                    }
                }
                Section("On this iPhone") {
                    let saved = savedPrompts
                    if saved.isEmpty {
                        Text("Nothing saved yet. Add a prompt above and it stays on this iPhone.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(saved) { prompt in
                        Button { insert(prompt.body) } label: {
                            VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                                Text(prompt.title)
                                Text(prompt.body).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }
                        }
                        .contextMenu {
                            Button("Use", systemImage: "text.insert") { insert(prompt.body) }
                            Button("Delete", systemImage: "trash", role: .destructive) {
                                Task { await model.deletePrompt(id: prompt.id) }
                            }
                        }
                    }
                }
            }
            .searchable(text: $query, prompt: "Search the marketplace")
            .navigationTitle("Marketplace")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { ModulaCloseButton(style: .toolbar) } }
            .navigationDestination(item: $selected) { prompt in
                marketDetail(prompt)
            }
            .accessibilityIdentifier("nodus.chat.marketplace")
        }
    }

    private var queryTrimmed: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var filtered: [NodusMarketPrompt] {
        NodusMarketCatalog.prompts.filter { prompt in
            let matchesCategory = category == nil || prompt.category == category
            let needle = queryTrimmed.lowercased()
            let matchesQuery = needle.isEmpty || prompt.title.lowercased().contains(needle) || prompt.summary.lowercased().contains(needle)
            return matchesCategory && matchesQuery
        }
    }

    private var savedPrompts: [NodusPrompt] {
        let needle = queryTrimmed.lowercased()
        return model.library.prompts.filter { prompt in
            needle.isEmpty || prompt.title.lowercased().contains(needle) || prompt.body.lowercased().contains(needle)
        }
    }

    private var projectID: UUID? {
        model.activeConversation.flatMap { model.library.project(for: $0.id)?.id }
    }

    private func featuredCard(_ prompt: NodusMarketPrompt) -> some View {
        Button { selected = prompt } label: {
            VStack(alignment: .leading, spacing: 10) {
                NodusStudioGlyph(symbol: prompt.symbol)
                Text(prompt.title).font(.headline).foregroundStyle(.primary)
                Text(prompt.summary).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                Text(prompt.category.title)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(app.appearance.liveAccent)
            }
            .padding(14)
            .frame(width: 210, alignment: .leading)
            .modulaChrome(in: RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous), opaque: false)
        }
        .buttonStyle(.plain)
    }

    private func categoryChip(_ value: NodusMarketCategory?, title: String) -> some View {
        let on = category == value
        return Button { category = value } label: {
            Text(title)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, ModulaSpacing.sm)
                .padding(.vertical, 7)
                .foregroundStyle(on ? Color.white : Color.primary)
                .background(on ? AnyShapeStyle(app.appearance.liveAccent) : AnyShapeStyle(Color.secondary.opacity(0.12)), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func marketRow(_ prompt: NodusMarketPrompt) -> some View {
        HStack(spacing: ModulaSpacing.sm) {
            Button { selected = prompt } label: {
                HStack(spacing: ModulaSpacing.sm) {
                    NodusStudioGlyph(symbol: prompt.symbol)
                    VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                        Text(prompt.title).foregroundStyle(.primary)
                        Text(prompt.summary).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    }
                }
            }
            .buttonStyle(.plain)
            Spacer(minLength: 8)
            addButton(prompt)
        }
        .contextMenu {
            Button("Use", systemImage: "text.insert") { insert(prompt.body) }
            Button(isSaved(prompt) ? "Remove" : "Add", systemImage: isSaved(prompt) ? "minus.circle" : "plus.circle") {
                isSaved(prompt) ? remove(prompt) : add([prompt])
            }
            Menu("Category", systemImage: prompt.category.symbol) {
                Button(prompt.category.title) { category = prompt.category }
            }
        }
    }

    private func addButton(_ prompt: NodusMarketPrompt) -> some View {
        Button(isSaved(prompt) ? "Added" : "Add") {
            if isSaved(prompt) { remove(prompt) } else { add([prompt]) }
        }
        .font(.subheadline.weight(.semibold))
        .padding(.horizontal, ModulaSpacing.sm)
        .padding(.vertical, 6)
        .foregroundStyle(isSaved(prompt) ? Color.secondary : app.appearance.liveAccent)
        .background(Color.secondary.opacity(isSaved(prompt) ? 0.12 : 0.14), in: Capsule())
        .buttonStyle(.plain)
        .accessibilityLabel(isSaved(prompt) ? "Remove \(prompt.title)" : "Add \(prompt.title)")
    }

    private func marketDetail(_ prompt: NodusMarketPrompt) -> some View {
        List {
            Section {
                HStack(spacing: ModulaSpacing.sm) {
                    NodusStudioGlyph(symbol: prompt.symbol, size: 48)
                    VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
                        Text(prompt.title).font(.title3.weight(.semibold))
                        Text(prompt.category.title)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(app.appearance.liveAccent)
                    }
                }
                .padding(.vertical, ModulaSpacing.xxs)
                Text(prompt.summary).foregroundStyle(.secondary)
            }
            Section("Prompt") {
                Text(prompt.body).textSelection(.enabled)
            }
            Section {
                Button("Use in this chat", systemImage: "text.insert") { insert(prompt.body) }
                Button(isSaved(prompt) ? "Remove from this iPhone" : "Add to this iPhone", systemImage: isSaved(prompt) ? "minus.circle" : "plus.circle") {
                    isSaved(prompt) ? remove(prompt) : add([prompt])
                }
            } footer: {
                Text("Using a prompt puts it in the composer. Adding it keeps a copy with your saved prompts.")
            }
        }
        .navigationTitle(prompt.title)
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("nodus.chat.marketplace.detail")
    }

    private func isSaved(_ prompt: NodusMarketPrompt) -> Bool {
        model.library.prompts.contains { $0.title == prompt.title }
    }

    private func add(_ prompts: [NodusMarketPrompt]) {
        Task {
            for prompt in prompts where !isSaved(prompt) {
                await model.savePrompt(title: prompt.title, body: prompt.body, projectID: projectID)
            }
        }
    }

    private func remove(_ prompt: NodusMarketPrompt) {
        guard let saved = model.library.prompts.first(where: { $0.title == prompt.title }) else { return }
        Task { await model.deletePrompt(id: saved.id) }
    }

    private func insert(_ body: String) {
        let current = model.input.trimmingCharacters(in: .whitespacesAndNewlines)
        model.input = current.isEmpty ? body : current + "\n" + body
        dismiss()
    }
}

struct NodusSkillsSheet: View {
    @Bindable var model: NodusChatViewModel

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("A skill adds one instruction line for this chat. Nodus reads it with your question. It does not gain a new tool.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Section {
                    ForEach(NodusSkill.allCases) { skill in
                        let on = model.activeSkills.contains(skill)
                        Button {
                            HapticEngine.shared.play(.selection)
                            Task { await model.toggleSkill(skill) }
                        } label: {
                            HStack(spacing: ModulaSpacing.sm) {
                                NodusStudioGlyph(symbol: skill.symbol)
                                VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                                    Text(skill.title).foregroundStyle(.primary)
                                    Text(skill.instruction).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                                    .font(.title3)
                                    .foregroundStyle(on ? AnyShapeStyle(TintShapeStyle()) : AnyShapeStyle(Color.secondary))
                                    .contentTransition(.symbolEffect(.replace))
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .animation(.spring(duration: 0.32, bounce: 0.28), value: model.activeSkills.map(\.rawValue))
            .navigationTitle("Skills")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { ModulaCloseButton(style: .toolbar) } }
            .accessibilityIdentifier("nodus.chat.skills")
        }
    }
}

struct NodusPersonaSheet: View {
    @Bindable var model: NodusChatViewModel
    @State private var custom = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(NodusPersonaPreset.allCases) { preset in
                        let selected = model.activePersona == preset.instruction
                        Button {
                            Task { await model.setPersona(preset.instruction) }
                        } label: {
                            HStack(spacing: ModulaSpacing.sm) {
                                NodusStudioGlyph(symbol: preset.symbol)
                                VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                                    Text(preset.title).foregroundStyle(.primary)
                                    Text(preset.instruction.isEmpty ? "No extra instruction." : preset.instruction)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if selected {
                                    Image(systemName: "checkmark.circle.fill")
                                        .foregroundStyle(.tint)
                                        .transition(.scale.combined(with: .opacity))
                                }
                            }
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    Text("Voice")
                } footer: {
                    Text("A persona is an instruction written on this iPhone. It does not switch Nodus to another model.")
                }
                Section("Your own") {
                    TextField("How should Nodus answer in this chat?", text: $custom, axis: .vertical)
                        .lineLimit(3 ... 6)
                    Button("Use this persona") {
                        Task { await model.setPersona(custom) }
                    }
                    .disabled(custom.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .navigationTitle("Persona")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { ModulaCloseButton(style: .toolbar) } }
            .onAppear { custom = model.activePersona }
            .animation(.spring(duration: 0.32, bounce: 0.25), value: model.activePersona)
            .accessibilityIdentifier("nodus.chat.persona")
        }
    }
}

struct NodusCustomiseSheet: View {
    @Environment(AppEnvironment.self) private var app
    @Bindable var model: NodusChatViewModel

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("A reply in this chat.")
                        .font(model.messageFont)
                        .padding(model.messageDensity == "compact" ? 8 : 12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(selectedTint.color(accent: app.appearance.liveAccent).opacity(0.22), in: RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous))
                        .animation(.spring(duration: 0.35, bounce: 0.2), value: model.messageTextSize)
                        .animation(.spring(duration: 0.35, bounce: 0.2), value: model.messageDensity)
                        .animation(.spring(duration: 0.35, bounce: 0.25), value: selectedTint)
                    if model.showMessageTimes {
                        Text(Date.now, style: .time)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Preview")
                }
                Section("Colour") {
                    HStack(spacing: 10) {
                        ForEach(NodusChatTint.allCases) { tint in
                            let selected = selectedTint == tint
                            Button {
                                guard let conversation = model.activeConversation else { return }
                                Task { await model.setColor(conversation, color: tint == .accent ? "" : tint.rawValue) }
                            } label: {
                                Circle()
                                    .fill(tint.color(accent: app.appearance.liveAccent))
                                    .frame(width: selected ? 36 : 28, height: selected ? 36 : 28)
                                    .overlay {
                                        if selected {
                                            Image(systemName: "checkmark").font(.caption.weight(.bold)).foregroundStyle(.white)
                                        }
                                    }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(tint.title)
                        }
                    }
                    .animation(.spring(duration: 0.35, bounce: 0.3), value: selectedTint)
                }
                Section("Messages") {
                    ModulaSegmentedControl("Text", selection: textSizeBinding, segments: [("small", "Small"), ("regular", "Regular"), ("large", "Large")])
                    ModulaSegmentedControl("Spacing", selection: densityBinding, segments: [("comfortable", "Comfortable"), ("compact", "Compact")])
                    Toggle("Show the time on each message", isOn: timesBinding)
                }
                Section {
                    Text("Colour, text size, spacing, and timestamps change this chat’s look. Instructions, Search, and Memory stay in Chat Settings.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Customise")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { ModulaCloseButton(style: .toolbar) } }
            .accessibilityIdentifier("nodus.chat.customise")
        }
    }

    private var selectedTint: NodusChatTint {
        let name = model.activeConversation.flatMap { model.library.placement(for: $0.id)?.color } ?? ""
        return NodusChatTint(rawValue: name) ?? .accent
    }

    private var densityBinding: Binding<String> {
        Binding(get: { model.messageDensity }, set: { value in Task { await model.setMessageDensity(value) } })
    }

    private var timesBinding: Binding<Bool> {
        Binding(get: { model.showMessageTimes }, set: { value in Task { await model.setShowTimes(value) } })
    }

    private var textSizeBinding: Binding<String> {
        Binding(get: { model.messageTextSize }, set: { value in Task { await model.setMessageTextSize(value) } })
    }
}

struct NodusRemoteSheet: View {
    var pathStatus: String
    var interfaceName: String
    var searchOn: Bool
    var webCitations: Int

    var body: some View {
        NavigationStack {
            List {
                Section("This iPhone") {
                    LabeledContent("Network", value: pathStatus)
                    LabeledContent("Interface", value: interfaceName)
                }
                Section("What can leave") {
                    LabeledContent("Nodus", value: "Stays here")
                    LabeledContent("Pictures", value: "Stay here")
                    LabeledContent("Memory", value: "Stays here")
                    LabeledContent("Search", value: searchOn ? "Query only, when you send" : "Off")
                    LabeledContent("Web sources in this chat", value: "\(webCitations)")
                }
                Section {
                    Text("Turn Search on from the composer or from Chat Settings. This page only shows the connection. It does not send anything.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Remote")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { ModulaCloseButton(style: .toolbar) } }
            .accessibilityIdentifier("nodus.chat.remote")
        }
    }
}

enum NodusChatFunction: String, CaseIterable, Identifiable {
    case speak, note, prompt, time

    var id: String { rawValue }

    var title: String {
        switch self {
        case .speak: "Speak last reply"
        case .note: "Save reply as a note"
        case .prompt: "Save reply as a prompt"
        case .time: "Insert the time"
        }
    }

    var detail: String {
        switch self {
        case .speak: "Read it aloud on this iPhone."
        case .note: "Keep it on the chat. Notes are not sent to Nodus."
        case .prompt: "Keep it with your saved prompts on this iPhone."
        case .time: "Put the current time into the composer."
        }
    }

    var symbol: String {
        switch self {
        case .speak: "speaker.wave.2"
        case .note: "note.text"
        case .prompt: "text.quote"
        case .time: "clock"
        }
    }
}

struct NodusFunctionsSheet: View {
    var lastReply: String?
    var onSelect: (NodusChatFunction) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if let lastReply, !lastReply.isEmpty {
                        Text(lastReply).font(.subheadline).lineLimit(6)
                    } else {
                        Text("No reply yet. Speak, note, and prompt use the latest Nodus reply.")
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Latest reply")
                }
                Section {
                    ForEach(NodusChatFunction.allCases) { function in
                        Button {
                            onSelect(function)
                            dismiss()
                        } label: {
                            HStack(spacing: ModulaSpacing.sm) {
                                NodusStudioGlyph(symbol: function.symbol)
                                VStack(alignment: .leading, spacing: ModulaSpacing.hairline) {
                                    Text(function.title).foregroundStyle(.primary)
                                    Text(function.detail).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                        .disabled(function != .time && (lastReply?.isEmpty != false))
                    }
                }
            }
            .navigationTitle("Reply tools")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { ModulaCloseButton(style: .toolbar) } }
            .accessibilityIdentifier("nodus.chat.functions")
        }
    }
}


// MARK: - Find 436: dot-grid ripple tied to a real signal

/// The ripple's arithmetic, kept pure so it can be tested without a
/// microphone. `signal` is a measured microphone level or a finger
/// actually on the grid; with no signal every dot rests at its own size,
/// and under Reduce Motion the grid is still whatever the signal does.
enum ModulaDotRipple {
    static func scale(distance: Double, signal: Double, intensity: Double,
                      reduceMotion: Bool) -> Double {
        guard !reduceMotion else { return 1 }
        let signal = min(1, max(0, signal))
        let intensity = min(1, max(0, intensity))
        guard signal > 0, intensity > 0 else { return 1 }
        // The wave reaches further the louder the signal is, and rings
        // fall away with distance instead of the whole grid swelling.
        let reach = 60 + signal * 220
        guard distance < reach else { return 1 }
        let falloff = 1 - distance / reach
        let ring = 0.5 + 0.5 * cos(distance / 18)
        return 1 + signal * intensity * falloff * ring * 1.8
    }
}

struct ModulaDotGridRipple: View {
    /// Measured microphone level, 0...1 (zero when not listening).
    let audioLevel: Double
    let intensity: Double
    let colour: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Where a finger is on the grid right now, in unit space, and
    /// whether one is there at all. Touch is the other real signal.
    @State private var touch: CGPoint?

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let centre = touch.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
                ?? CGPoint(x: size.width / 2, y: size.height / 2)
            let signal = max(audioLevel, touch == nil ? 0 : 0.65)
            Canvas { context, canvasSize in
                let spacing: CGFloat = 22
                var y = spacing / 2
                while y < canvasSize.height {
                    var x = spacing / 2
                    while x < canvasSize.width {
                        let distance = Double(hypot(x - centre.x, y - centre.y))
                        let scale = ModulaDotRipple.scale(distance: distance, signal: signal,
                                                          intensity: intensity,
                                                          reduceMotion: reduceMotion)
                        let radius = 2.2 * scale
                        let rect = CGRect(x: x - radius, y: y - radius,
                                          width: radius * 2, height: radius * 2)
                        context.fill(Path(ellipseIn: rect),
                                     with: .color(colour.opacity(0.25 + 0.35 * min(1, scale - 1))))
                        x += spacing
                    }
                    y += spacing
                }
            }
            .contentShape(Rectangle())
            // Simultaneous, so a finger on the grid ripples it without
            // trapping the sheet's own scrolling.
            .simultaneousGesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        guard size.width > 0, size.height > 0 else { return }
                        touch = CGPoint(x: min(1, max(0, value.location.x / size.width)),
                                        y: min(1, max(0, value.location.y / size.height)))
                    }
                    .onEnded { _ in touch = nil }
            )
        }
        // Decoration over nothing essential: the level and the recording
        // state are spoken in words beside it.
        .accessibilityHidden(true)
    }
}

// MARK: - Find 439: voice entry with peeking context cards

/// One real piece of context already attached to this Moliboo chat.
/// Cards are built only from that chat's own state; encrypted message
/// chats are never read here, so nothing can cross that boundary.
struct MolibooVoiceContextCard: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let detail: String
    let symbol: String
}

/// Talking to your Moliboo, with what is already in the chat shown
/// before a word is spoken. The microphone feeds on-device recognition
/// only (`NodusDictation` refuses a server fallback), the transcript
/// lands in the draft, and nothing is sent until the person taps Send
/// in the chat themselves. Consent is asked on every opening and never
/// remembered.
struct MolibooVoiceEntryView: View {
    let cards: [MolibooVoiceContextCard]
    let draft: String
    let accent: Color
    @ObservedObject var dictation: NodusDictation
    /// Starts dictation and hands back the session it created, if any.
    var onTalk: () -> Int?
    @Environment(\.dismiss) private var dismiss
    @State private var consented = false
    /// The session this sheet started, and only that one. Closing the
    /// sheet or withdrawing consent ends it in every phase — a pending
    /// permission answer included — while a composer session that was
    /// already running when the sheet opened is never touched.
    @State private var sheetSession: Int?

    private var isOwnSession: Bool { dictation.isSessionActive(sheetSession) }
    private var isOwnListening: Bool { isOwnSession && dictation.isListening }
    @AppStorage("moliboo.voice.rippleIntensity") private var intensity = 0.7

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: ModulaSpacing.md) {
                    Text("What is already in this chat")
                        .font(.headline)
                    if cards.isEmpty {
                        Text("Nothing is attached to this chat yet.")
                            .font(.subheadline).foregroundStyle(.secondary)
                    } else {
                        // Peeking carousel: the next card shows its edge, so
                        // the row reads as more to see without a hidden gesture.
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: ModulaSpacing.sm) {
                                ForEach(cards) { card in
                                    VStack(alignment: .leading, spacing: ModulaSpacing.xs) {
                                        Image(systemName: card.symbol)
                                            .font(.title3).foregroundStyle(accent)
                                        Text(card.title).font(.subheadline.weight(.semibold))
                                        Text(card.detail).font(.caption)
                                            .foregroundStyle(.secondary)
                                        Spacer(minLength: 0)
                                    }
                                    .padding(ModulaSpacing.sm)
                                    // A floor, not a fixed height: the card grows
                                    // rather than truncating at large Dynamic Type.
                                    .frame(width: 230, alignment: .topLeading)
                                    .frame(minHeight: 132, alignment: .topLeading)
                                    .background(.quaternary.opacity(0.5),
                                                in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                                    .accessibilityElement(children: .combine)
                                }
                            }
                            .padding(.horizontal, 2)
                        }
                        .accessibilityIdentifier("moliboo.voice.context")
                    }
                    Text("These cards are this Moliboo chat's own context. Talking sends none of it anywhere, and your end-to-end encrypted chats are never read here.")
                        .font(.footnote).foregroundStyle(.secondary)

                    ModulaDotGridRipple(audioLevel: isOwnListening ? dictation.audioLevel : 0,
                                        intensity: intensity, colour: accent)
                        .frame(height: 170)
                        .background(.quaternary.opacity(0.3),
                                    in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    HStack {
                        Text("Ripple").font(.subheadline)
                        Slider(value: $intensity, in: 0...1)
                            .accessibilityLabel("Ripple intensity")
                            .accessibilityIdentifier("moliboo.voice.ripple")
                    }

                    if isOwnListening {
                        Label("Listening on this iPhone", systemImage: "mic.fill")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(.red)
                    } else if isOwnSession && dictation.isPending {
                        Text("Waiting for iOS to answer the microphone permission. Nothing is listening yet.")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else if dictation.isListening || dictation.isPending {
                        Text("Voice input is already running in the chat, so this sheet will not start a second one.")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else if let status = dictation.status {
                        Text(status).font(.footnote).foregroundStyle(.secondary)
                    }
                    if !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        VStack(alignment: .leading, spacing: ModulaSpacing.xxs) {
                            Text("In your draft").font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Text(draft).font(.subheadline)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(ModulaSpacing.sm)
                        .background(.quaternary.opacity(0.5),
                                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }

                    // Never disabled: withdrawing consent is honoured in
                    // every phase, a pending permission answer included.
                    Toggle("Transcribe my voice on this iPhone into the draft", isOn: $consented)
                        .font(.subheadline)
                        .onChange(of: consented) { _, isOn in
                            guard !isOn else { return }
                            dictation.stopSession(sheetSession)
                            sheetSession = nil
                        }
                        .accessibilityHint("Asked again every time. Audio is not uploaded, and nothing is sent until you tap Send in the chat.")
                        .accessibilityIdentifier("moliboo.voice.consent")

                    Button {
                        if isOwnListening {
                            dictation.finishSession(sheetSession)
                        } else {
                            sheetSession = onTalk()
                        }
                    } label: {
                        Label(isOwnListening ? "Stop" : "Talk",
                              systemImage: isOwnListening ? "stop.fill" : "mic.fill")
                            .frame(maxWidth: .infinity, minHeight: ModulaLayout.minimumTouch)
                    }
                    .buttonStyle(.modulaPrimary)
                    .disabled(!isOwnListening && (!consented || dictation.isPending || dictation.isListening))
                    .accessibilityIdentifier("moliboo.voice.talk")
                    Text("Nothing is sent by talking. Your words go into the draft, and only your own Send tap in the chat sends them.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .padding(ModulaSpacing.md)
            }
            .navigationTitle("Talk to your Moliboo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { dismiss() }
                        .accessibilityIdentifier("moliboo.voice.close")
                }
            }
        }
        .onAppear { consented = false }
        // Swiping the sheet away must never leave a live microphone
        // behind it, nor a pending permission chain that could open
        // one late: this sheet's own session is ended unconditionally
        // (finishing keeps the words already heard), and a session the
        // sheet did not start is left exactly as it was.
        .onDisappear { dictation.finishSession(sheetSession) }
    }
}
// End of Release-shipped Nodus Chat surface.
