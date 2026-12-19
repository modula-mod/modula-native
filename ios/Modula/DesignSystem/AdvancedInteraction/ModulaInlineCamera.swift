import AVFoundation
import SwiftUI
import UIKit

/// Shared inline camera card (Nodus chat + comment composer): live preview, shutter, flip,
/// flash, close, and optional short-video mode. Results go back as a UIImage or a movie file URL.
struct ModulaInlineCamera: View {
    enum Mode: String, CaseIterable { case photo = "Photo", video = "Video", boomerang = "Boomerang", handsFree = "Hands-free" }

    var modes: [Mode] = [.photo]
    /// Mode the camera starts in. Defaults to photo; callers opening straight into
    /// video pass `.video`. Falls back to the first available mode when the requested
    /// one isn't in `modes`.
    var initialMode: Mode = .photo
    var idPrefix = "camera"
    var height: CGFloat = 228
    var maxVideoSeconds: Double = 15
    var onPhoto: (UIImage) -> Void
    var onVideo: ((URL) -> Void)? = nil
    var onClose: () -> Void
    /// Self-timer choices (seconds). Empty hides the timer control.
    var timerOptions: [Int] = []

    @StateObject private var camera = ModulaInlineCameraSession()
    @State private var timerSeconds = 0
    @State private var countdown: Int?
    @State private var countdownTask: Task<Void, Never>?
    @State private var mode: Mode = .photo

    /// Mode switching is locked while recording or counting down.
    private var inlineModeSelection: Binding<Mode> {
        Binding(get: { mode }, set: { next in
            guard !camera.isRecording, countdown == nil else { return }
            mode = next
        })
    }
    @State private var flash: AVCaptureDevice.FlashMode = .off
    @State private var flashPulse = false
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            preview
            if flashPulse { Color.white.opacity(0.85).transition(.opacity) }
            if let countdown {
                Text("\(countdown)")
                    .font(.system(size: 96, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.4), radius: 12)
                    .contentTransition(.numericText(countsDown: true))
                    .transition(.scale.combined(with: .opacity))
                    .accessibilityLabel("Capturing in \(countdown)")
            }
            VStack(spacing: 0) {
                HStack(spacing: ModulaSpacing.xs) {
                    control("xmark", label: "Close camera", id: "\(idPrefix).close", action: onClose)
                    Spacer()
                    if camera.isRecording {
                        Label(Duration.seconds(camera.recordedSeconds).formatted(.time(pattern: .minuteSecond)), systemImage: "record.circle")
                            .font(.caption.monospacedDigit().weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10).frame(height: 30)
                            .background(.red, in: Capsule())
                            .transition(.scale.combined(with: .opacity))
                    }
                    Spacer()
                    if !timerOptions.isEmpty {
                        control(timerSeconds == 0 ? "timer" : "\(timerSeconds).circle", label: timerSeconds == 0 ? "Timer off" : "Timer \(timerSeconds) seconds", id: "\(idPrefix).timer") {
                            let cycle = [0] + timerOptions
                            let i = cycle.firstIndex(of: timerSeconds) ?? 0
                            timerSeconds = cycle[(i + 1) % cycle.count]
                            HapticEngine.shared.play(.selection)
                        }
                        .disabled(camera.isRecording || countdown != nil)
                    }
                    control(flashSymbol, label: "Flash \(flashLabel)", id: "\(idPrefix).flash") {
                        flash = switch flash { case .off: .auto; case .auto: .on; default: .off }
                        HapticEngine.shared.play(.selection)
                    }
                    control("arrow.triangle.2.circlepath.camera", label: "Flip camera", id: "\(idPrefix).flip") {
                        camera.flip()
                        HapticEngine.shared.play(.selection)
                    }
                    .disabled(camera.isRecording)
                }
                Spacer()
                if modes.count > 2 {
                    ModulaSegmentedControl(segments: modes.map { .init(id: $0, title: $0.rawValue) },
                                           selection: inlineModeSelection, forceScroll: true, compact: true,
                                           accessibilityLabel: "Camera mode",
                                           identifier: { "inline.camera.mode.\($0.rawValue)" })
                        .environment(\.colorScheme, .dark)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.bottom, ModulaSpacing.xs)
                }
                HStack {
                    if modes.count == 2 {
                        ModulaSegmentedControl(segments: modes.map { .init(id: $0, title: $0.rawValue) },
                                               selection: inlineModeSelection, compact: true,
                                               accessibilityLabel: "Camera mode",
                                               identifier: { "inline.camera.mode.\($0.rawValue)" })
                            .environment(\.colorScheme, .dark)
                        .frame(width: 120, alignment: .leading)
                    } else {
                        Color.clear.frame(width: 120, height: 1)
                    }
                    Spacer()
                    shutter
                    Spacer()
                    Color.clear.frame(width: 120, height: 1)
                }
                .padding(.bottom, ModulaSpacing.xxs)
            }
            .padding(10)
        }
        .frame(height: height)
        .clipShape(RoundedRectangle(cornerRadius: ModulaRadius.panel, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: ModulaRadius.panel, style: .continuous).strokeBorder(.white.opacity(0.18), lineWidth: 0.8) }
        .animation(.snappy, value: camera.isRecording)
        .accessibilityIdentifier(idPrefix)
        .onAppear {
            mode = modes.contains(initialMode) ? initialMode : (modes.first ?? .photo)
            camera.start(withAudio: modes.contains(where: { $0 != .photo }))
        }
        .onDisappear { countdownTask?.cancel(); countdown = nil; camera.stop() }
        .onChange(of: camera.finishedVideo) { _, url in
            if let url { onVideo?(url); camera.finishedVideo = nil }
        }
    }

    private var shutter: some View {
        Button {
            if camera.needsPermission {
                // The shutter is capture intent: asking here, from a
                // deliberate tap on the open card, is the one moment
                // the prompt may fire (B8).
                camera.requestPermission()
                return
            }
            if countdown != nil {
                countdownTask?.cancel()
                withAnimation(.snappy(duration: 0.2)) { countdown = nil }
                HapticEngine.shared.play(.selection)
                return
            }
            if camera.isRecording {
                camera.stopRecording()
                HapticEngine.shared.play(.lightImpact)
                return
            }
            let delay = mode == .handsFree ? max(timerSeconds, 3) : timerSeconds
            if delay > 0 { startCountdown(delay) } else { fire() }
        } label: {
            ZStack {
                Circle().strokeBorder(.white, lineWidth: 4).frame(width: 64, height: 64)
                if mode != .photo {
                    RoundedRectangle(cornerRadius: camera.isRecording ? 6 : 26, style: .continuous)
                        .fill(.red)
                        .frame(width: camera.isRecording ? 26 : 52, height: camera.isRecording ? 26 : 52)
                } else {
                    Circle().fill(.white).frame(width: 52, height: 52)
                        .overlay { Circle().stroke(app.appearance.liveAccent, lineWidth: 2).padding(3) }
                }
                if camera.isRecording {
                    Circle().trim(from: 0, to: min(camera.recordedSeconds / recordLimit, 1))
                        .stroke(.red, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .frame(width: 64, height: 64)
                }
            }
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: camera.isRecording)
            .animation(.spring(response: 0.3, dampingFraction: 0.8), value: mode)
        }
        .buttonStyle(.plain)
        .disabled(!camera.isReady && !camera.needsPermission)
        .accessibilityLabel(mode == .photo ? "Take photo" : (camera.isRecording ? "Stop recording" : "Record \(mode.rawValue)"))
        .accessibilityIdentifier("\(idPrefix).shutter")
    }

    private var recordLimit: Double { mode == .boomerang ? 1.5 : maxVideoSeconds }

    private func fire() {
        switch mode {
        case .photo:
            camera.capture(flash: flash) { image in onPhoto(image) }
            withAnimation(.easeOut(duration: 0.08)) { flashPulse = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { withAnimation(.easeIn(duration: 0.2)) { flashPulse = false } }
            HapticEngine.shared.play(.actionConfirmed)
        case .video, .handsFree, .boomerang:
            camera.startRecording(torch: flash == .on, maxSeconds: recordLimit)
            HapticEngine.shared.play(.lightImpact)
        }
    }

    private func startCountdown(_ seconds: Int) {
        countdownTask?.cancel()
        withAnimation(.snappy(duration: 0.2)) { countdown = seconds }
        countdownTask = Task { @MainActor in
            var left = seconds
            while left > 0 {
                HapticEngine.shared.play(.selection)
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
                left -= 1
                withAnimation(.snappy(duration: 0.2)) { countdown = left > 0 ? left : nil }
            }
            fire()
        }
    }

    private var flashSymbol: String {
        switch flash { case .on: "bolt.fill"; case .auto: "bolt.badge.automatic.fill"; default: "bolt.slash.fill" }
    }
    private var flashLabel: String {
        switch flash { case .on: "on"; case .auto: "auto"; default: "off" }
    }

    @ViewBuilder
    private var preview: some View {
        if camera.denied {
            notice("Camera access is off", symbol: "camera.fill", settings: true)
        } else if camera.needsPermission {
            permissionNotice
        } else if let message = camera.unavailable {
            notice(message, symbol: "camera", settings: false)
        } else {
            ModulaCameraLivePreview(session: camera.session).overlay(Color.black.opacity(0.05))
        }
    }

    /// Shown until the person asks for access themselves: a black
    /// live preview with a dead shutter would be a dead end, and
    /// asking on presentation is exactly what B8 forbids.
    private var permissionNotice: some View {
        VStack(spacing: ModulaSpacing.xs) {
            Image(systemName: "camera").font(.title2)
            Text("Camera access is needed to take a photo here.")
                .font(.footnote).multilineTextAlignment(.center)
            Button("Allow camera access") { camera.requestPermission() }
                .font(.footnote.weight(.semibold))
                .accessibilityIdentifier("\(idPrefix).allowCamera")
        }
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .secondarySystemBackground))
    }

    private func notice(_ title: String, symbol: String, settings: Bool) -> some View {
        VStack(spacing: ModulaSpacing.xs) {
            Image(systemName: symbol).font(.title2)
            Text(title).font(.footnote).multilineTextAlignment(.center)
            if settings {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
                .font(.footnote.weight(.semibold))
            }
        }
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .secondarySystemBackground))
    }

    private func control(_ symbol: String, label: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(.white)
                .contentTransition(ModulaEffectGate.reduceMotion(reduceMotion) ? .identity : .symbolEffect(.replace))
                .frame(width: 36, height: 36)
                .modulaGlass(in: Circle(), interactive: true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }
}

private struct ModulaCameraLivePreview: UIViewRepresentable {
    let session: AVCaptureSession
    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        return view
    }
    func updateUIView(_ uiView: PreviewView, context: Context) { uiView.previewLayer.session = session }
    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }
}

/// What presenting the camera may do about access (B8): run when
/// access is already granted, show the permission state when it has
/// never been asked for, and treat every other status as denied.
/// Presentation never requests — the ask belongs to an explicit tap
/// on the open card.
enum CameraPermissionGate {
    enum StartAction: Equatable { case run, askFirst, denied }

    static func startAction(for status: AVAuthorizationStatus) -> StartAction {
        switch status {
        case .authorized: return .run
        case .notDetermined: return .askFirst
        default: return .denied
        }
    }
}

private final class ModulaInlineCameraSession: NSObject, ObservableObject, AVCapturePhotoCaptureDelegate, AVCaptureFileOutputRecordingDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    @Published var denied = false
    /// Access has never been asked for. The camera card shows its
    /// permission state instead of asking: a request fired from
    /// presentation (or a pre-warm) can land while no stable
    /// presenter exists, and iOS then defers the prompt to the next
    /// activation over a black screen (B8). Only an explicit tap on
    /// the open card — the enable button, or the shutter itself —
    /// asks.
    @Published var needsPermission = false
    @Published var unavailable: String?
    @Published var isReady = false
    @Published var isRecording = false
    @Published var recordedSeconds: Double = 0
    @Published var finishedVideo: URL?
    private let photoOutput = AVCapturePhotoOutput()
    private let movieOutput = AVCaptureMovieFileOutput()
    private let queue = DispatchQueue(label: "modula.inline.camera")
    private var position: AVCaptureDevice.Position = .back
    private var onCapture: ((UIImage) -> Void)?
    private var configuredOutputs = false
    private var withAudio = false
    private var timer: Timer?
    private var device: AVCaptureDevice?

    func start(withAudio: Bool) {
        self.withAudio = withAudio
        switch CameraPermissionGate.startAction(for: AVCaptureDevice.authorizationStatus(for: .video)) {
        case .run: configureAndRun()
        case .askFirst: needsPermission = true
        case .denied: denied = true
        }
    }

    /// The one place camera access is asked for, reached only from
    /// an explicit tap on the open camera card (B8).
    func requestPermission() {
        AVCaptureDevice.requestAccess(for: .video) { granted in
            DispatchQueue.main.async {
                self.needsPermission = false
                if granted { self.configureAndRun() } else { self.denied = true }
            }
        }
    }

    func stop() {
        if isRecording { stopRecording() }
        queue.async { [session] in if session.isRunning { session.stopRunning() } }
        isReady = false
    }

    func flip() {
        position = position == .back ? .front : .back
        if AVCaptureDevice.authorizationStatus(for: .video) == .authorized { configureAndRun() }
    }

    func capture(flash: AVCaptureDevice.FlashMode, _ handler: @escaping (UIImage) -> Void) {
        guard isReady else { return }
        onCapture = handler
        queue.async { [photoOutput] in
            let settings = AVCapturePhotoSettings()
            if photoOutput.supportedFlashModes.contains(flash) { settings.flashMode = flash }
            photoOutput.capturePhoto(with: settings, delegate: self)
        }
    }

    func startRecording(torch: Bool, maxSeconds: Double) {
        guard isReady, !movieOutput.isRecording else { return }
        let url = FileManager.default.temporaryDirectory.appending(path: "comment-\(UUID().uuidString).mov")
        queue.async { [movieOutput, device] in
            if torch, let device, device.hasTorch, (try? device.lockForConfiguration()) != nil {
                device.torchMode = .on
                device.unlockForConfiguration()
            }
            movieOutput.maxRecordedDuration = CMTime(seconds: maxSeconds, preferredTimescale: 600)
            movieOutput.startRecording(to: url, recordingDelegate: self)
        }
        isRecording = true
        recordedSeconds = 0
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] timer in
            // The owner is gone (sheet/row dismissed mid-recording or playback): stop the run-loop timer too.
            guard self != nil else { timer.invalidate(); return }
            DispatchQueue.main.async { self?.recordedSeconds += 0.1 }
        }
    }

    func stopRecording() {
        queue.async { [movieOutput] in if movieOutput.isRecording { movieOutput.stopRecording() } }
    }

    nonisolated func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        guard error == nil, let data = photo.fileDataRepresentation(), let image = UIImage(data: data) else { return }
        DispatchQueue.main.async {
            self.onCapture?(image)
            self.onCapture = nil
        }
    }

    nonisolated func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL, from connections: [AVCaptureConnection], error: Error?) {
        let ok = error == nil || ((error as NSError?)?.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool) == true
        queue.async { [device] in
            if let device, device.hasTorch, device.torchMode == .on, (try? device.lockForConfiguration()) != nil {
                device.torchMode = .off
                device.unlockForConfiguration()
            }
        }
        DispatchQueue.main.async {
            self.timer?.invalidate()
            self.isRecording = false
            if ok { self.finishedVideo = outputFileURL }
        }
    }

    private func configureAndRun() {
        queue.async { [weak self] in
            guard let self else { return }
            self.session.beginConfiguration()
            self.session.sessionPreset = self.withAudio ? .high : .photo
            self.session.inputs.forEach { self.session.removeInput($0) }
            guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: self.position),
                  let input = try? AVCaptureDeviceInput(device: device),
                  self.session.canAddInput(input) else {
                self.session.commitConfiguration()
                DispatchQueue.main.async { self.unavailable = "Camera isn't available here"; self.isReady = false }
                return
            }
            self.session.addInput(input)
            self.device = device
            if self.withAudio, AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
               let mic = AVCaptureDevice.default(for: .audio), let audio = try? AVCaptureDeviceInput(device: mic), self.session.canAddInput(audio) {
                self.session.addInput(audio)
            }
            if !self.configuredOutputs {
                if self.session.canAddOutput(self.photoOutput) { self.session.addOutput(self.photoOutput) }
                if self.withAudio, self.session.canAddOutput(self.movieOutput) { self.session.addOutput(self.movieOutput) }
                self.configuredOutputs = true
            }
            if let connection = self.movieOutput.connection(with: .video), connection.isVideoMirroringSupported {
                connection.automaticallyAdjustsVideoMirroring = false
                connection.isVideoMirrored = self.position == .front
            }
            self.session.commitConfiguration()
            if !self.session.isRunning { self.session.startRunning() }
            DispatchQueue.main.async { self.unavailable = nil; self.isReady = true }
            // Ask for the microphone lazily so video has sound next time.
            if self.withAudio, AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                AVCaptureDevice.requestAccess(for: .audio) { granted in if granted { self.configureAndRun() } }
            }
        }
    }
}
