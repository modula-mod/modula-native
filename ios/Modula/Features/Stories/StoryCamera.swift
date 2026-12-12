import AVFoundation
import CoreImage
import PhotosUI
import SwiftUI
import UIKit
import Vision

// MARK: - Create Story v3 — full-bleed camera (Instagram/Snapchat/TikTok style)
//
// Everything here runs on device: AVFoundation capture, Core Image filters, Vision person
// segmentation (portrait blur / green screen) and Vision face tracking for face effects.

enum StoryCaptureMode: String, CaseIterable, Identifiable, Sendable {
    case text = "Create", photo = "Photo", video = "Video", boomerang = "Boomerang", handsFree = "Hands-free", ar = "AR", layout = "Layout"
    var id: String { rawValue }
}

/// CM7 pure camera decisions, kept value-typed so they can be tested
/// without a camera, a permission prompt or a phone.
enum StoryCameraLayout {
    static let minimumControl: CGFloat = 44
}

enum StoryCameraAudioTruth {
    /// True only once we know the session has no microphone input.
    /// While the system prompt is still undecided we claim nothing;
    /// after a refusal, a restriction, or a failed input, the camera
    /// must say the video will record without sound before recording.
    static func recordsWithoutSound(status: AVAuthorizationStatus, inputAdded: Bool) -> Bool {
        !inputAdded && status != .notDetermined
    }

    static let withoutSoundMessage = "Microphone off — video will record without sound"
}

enum StoryCameraRecordAction {
    /// The explicit VoiceOver Record action exists only where a hold
    /// or tap could really start a recording right now.
    static func isAvailable(mode: StoryCaptureMode, canVideo: Bool, isRecording: Bool, isReady: Bool, countingDown: Bool) -> Bool {
        guard canVideo, !isRecording, isReady, !countingDown else { return false }
        switch mode {
        // Video, Hands-free and Boomerang already record on the
        // default tap; only Photo hides recording behind a hold.
        case .photo: return true
        case .text, .video, .boomerang, .handsFree, .ar, .layout: return false
        }
    }
}

enum StoryCameraEffect: String, CaseIterable, Identifiable, Sendable {
    case none, beauty, portrait, greenScreen, glasses, crown, bear, hearts, moliboo
    var id: String { rawValue }
    var title: String {
        switch self {
        case .none: "None"
        case .beauty: "Smooth"
        case .portrait: "Portrait"
        case .greenScreen: "Backdrop"
        case .glasses: "Shades"
        case .crown: "Crown"
        case .bear: "Bear"
        case .hearts: "Hearts"
        case .moliboo: "Moliboo"
        }
    }
    var glyph: String {
        switch self {
        case .none: "⊘"
        case .beauty: "✨"
        case .portrait: "🌫️"
        case .greenScreen: "🏝️"
        case .glasses: "🕶️"
        case .crown: "👑"
        case .bear: "🐻"
        case .hearts: "😍"
        case .moliboo: "🫧"
        }
    }
    var needsSegmentation: Bool { self == .portrait || self == .greenScreen }
    var needsFaces: Bool {
        switch self {
        case .glasses, .crown, .bear, .hearts, .moliboo: true
        default: false
        }
    }
}

/// Processes camera frames through Vision + Core Image and publishes the result for display and capture.
private final class StoryCameraEngine: NSObject, ObservableObject, AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureFileOutputRecordingDelegate, @unchecked Sendable {
    let session = AVCaptureSession()
    @Published var frame: CGImage?
    @Published var faces: [CGRect] = []
    @Published var denied = false
    @Published var unavailable: String?
    @Published var isReady = false
    @Published var isRecording = false
    @Published var recordedSeconds: Double = 0
    @Published var finishedVideo: URL?
    @Published var zoom: CGFloat = 1
    @Published var position: AVCaptureDevice.Position = .back
    @Published var recordsWithoutSound = false

    private let videoOutput = AVCaptureVideoDataOutput()
    private let movieOutput = AVCaptureMovieFileOutput()
    private let sessionQueue = DispatchQueue(label: "modula.story.camera.session")
    private let frameQueue = DispatchQueue(label: "modula.story.camera.frames", qos: .userInteractive)
    private let ciContext = CIContext(options: [.cacheIntermediates: false])
    private let lock = NSLock()
    private var filterID = "none"
    private var effect: StoryCameraEffect = .none
    private var backdrop: CIImage?
    // P9 Stage 1: the selected effect's registry spec, the browser
    // strength slider, and face tracking for Forge face effects
    // (which have no StoryCameraEffect of their own; the registry
    // has no face effects in Stage 1, so this is reserved).
    private var effectSpec: CameraEffectSpec?
    private var effectIntensity: Double = 1
    private var faceTrackingOverride = false
    // P9 Stage 2: a spec's segmentation section (background blur /
    // replace) runs here, in the same frame path the captured still
    // is flattened from — never preview-only.
    private var specSegmentation: CameraEffectTracking.Segmentation?
    private var segmentationBackdrop: CIImage?
    private var device: AVCaptureDevice?
    private var configured = false
    private var frameIndex = 0
    private var lastFaces: [CGRect] = []
    private var timer: Timer?

    // MARK: Settings (main → frame queue)

    func set(filter id: String) { lock.withLock { filterID = id } }

    // P9 Stage 1: the selected effect's spec, strength and face
    // tracking. All three are lock-guarded and read on the frame
    // queue alongside filterID / effect.
    func set(spec: CameraEffectSpec?) {
        lock.withLock {
            effectSpec = spec
            specSegmentation = spec?.tracking?.segmentation
            if specSegmentation == nil { segmentationBackdrop = nil }
        }
    }
    /// The downloaded replace-background for a spec segmentation
    /// effect (loaded by the stage via CameraARAssetLoader).
    func set(segmentationBackdrop image: UIImage?) {
        let ci = image.flatMap { $0.cgImage.map { CIImage(cgImage: $0) } }
        lock.withLock { segmentationBackdrop = ci }
    }
    func set(intensity value: Double) { lock.withLock { effectIntensity = min(max(value, 0), 1) } }
    func set(faceTracking enabled: Bool) {
        let clearsFaces = lock.withLock { () -> Bool in
            faceTrackingOverride = enabled
            let clear = !enabled && !effect.needsFaces
            if clear { lastFaces = [] }
            return clear
        }
        if clearsFaces { faces = [] }
    }
    func set(effect value: StoryCameraEffect) { lock.withLock { effect = value; if !value.needsFaces { lastFaces = [] } } ; if !value.needsFaces { faces = [] } }
    func set(backdrop image: UIImage?) {
        let ci = image.flatMap { $0.cgImage.map { CIImage(cgImage: $0) } }
        lock.withLock { backdrop = ci }
    }

    // MARK: Lifecycle

    func start() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: configureAndRun()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { granted in
                DispatchQueue.main.async { if granted { self.configureAndRun() } else { self.denied = true } }
            }
        default: denied = true
        }
    }

    func stop() {
        if isRecording { stopRecording() }
        sessionQueue.async { [session] in if session.isRunning { session.stopRunning() } }
        isReady = false
    }

    func flip() {
        position = position == .back ? .front : .back
        zoom = 1
        // The shutter stays disabled while the session restarts (configureAndRun
        // sets isReady again once the new camera is running).
        isReady = false
        configureAndRun()
    }

    func setZoom(_ value: CGFloat) {
        sessionQueue.async { [weak self] in
            guard let self, let device = self.device else { return }
            let limit = min(device.activeFormat.videoMaxZoomFactor, 10)
            let clamped = min(max(value, 1), limit)
            if (try? device.lockForConfiguration()) != nil {
                device.videoZoomFactor = clamped
                device.unlockForConfiguration()
            }
            DispatchQueue.main.async { self.zoom = clamped }
        }
    }

    func setTorch(_ on: Bool) {
        sessionQueue.async { [weak self] in
            guard let device = self?.device, device.hasTorch, (try? device.lockForConfiguration()) != nil else { return }
            device.torchMode = on ? .on : .off
            device.unlockForConfiguration()
        }
    }

    func startRecording(maxSeconds: Double, torch: Bool) {
        guard isReady, !isRecording else { return }
        let url = FileManager.default.temporaryDirectory.appending(path: "story-\(UUID().uuidString).mov")
        if torch, position == .back { setTorch(true) }
        sessionQueue.async { [movieOutput, position] in
            if let connection = movieOutput.connection(with: .video) {
                StoryCameraEngine.orient(connection, position: position)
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
        sessionQueue.async { [movieOutput] in if movieOutput.isRecording { movieOutput.stopRecording() } }
    }

    nonisolated func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL, from connections: [AVCaptureConnection], error: Error?) {
        let ok = error == nil || ((error as NSError?)?.userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool) == true
        setTorch(false)
        DispatchQueue.main.async {
            self.timer?.invalidate()
            self.isRecording = false
            if ok { self.finishedVideo = outputFileURL }
        }
    }

    private func configureAndRun() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            let position = DispatchQueue.main.sync { self.position }
            // Stop first. AVCaptureVideoDataOutput physically rotates the
            // buffers it delivers, and that rotation (plus mirroring) is part
            // of the capture render pipeline, which is built when the session
            // starts. Reconfiguring the input while the session is running
            // leaves the old pipeline in place, so the new camera's frames
            // come through with the previous camera's rotation — that is why
            // the front camera preview came out sideways while the back camera
            // (configured before the first startRunning) was fine. Stopping
            // here guarantees the pipeline is rebuilt for the new camera on
            // the restart below. No-op on first start (session not running).
            if self.session.isRunning { self.session.stopRunning() }
            self.session.beginConfiguration()
            if self.session.canSetSessionPreset(.hd1920x1080) { self.session.sessionPreset = .hd1920x1080 }
            self.session.inputs.forEach { self.session.removeInput($0) }
            guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position),
                  let input = try? AVCaptureDeviceInput(device: device),
                  self.session.canAddInput(input) else {
                self.session.commitConfiguration()
                DispatchQueue.main.async { self.unavailable = "Camera isn't available here"; self.isReady = false }
                return
            }
            self.session.addInput(input)
            self.device = device
            let audioStatus = AVCaptureDevice.authorizationStatus(for: .audio)
            var audioInputAdded = false
            if audioStatus == .authorized,
               let mic = AVCaptureDevice.default(for: .audio), let audio = try? AVCaptureDeviceInput(device: mic), self.session.canAddInput(audio) {
                self.session.addInput(audio)
                audioInputAdded = true
            }
            let withoutSound = StoryCameraAudioTruth.recordsWithoutSound(status: audioStatus, inputAdded: audioInputAdded)
            DispatchQueue.main.async { self.recordsWithoutSound = withoutSound }
            if !self.configured {
                self.videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
                self.videoOutput.alwaysDiscardsLateVideoFrames = true
                self.videoOutput.setSampleBufferDelegate(self, queue: self.frameQueue)
                if self.session.canAddOutput(self.videoOutput) { self.session.addOutput(self.videoOutput) }
                if self.session.canAddOutput(self.movieOutput) { self.session.addOutput(self.movieOutput) }
                self.configured = true
            }
            self.session.commitConfiguration()
            // Orient AFTER commit, while the session is still stopped.
            // Swapping the input re-negotiates the output connections and can
            // reset videoRotationAngle / isVideoMirrored to their defaults, so
            // orienting before commit can be wiped by the commit itself.
            // Setting them here is the last word, and the restart below builds
            // the render pipeline with these values.
            for output in [self.videoOutput as AVCaptureOutput, self.movieOutput] {
                if let connection = output.connection(with: .video) {
                    StoryCameraEngine.orient(connection, position: position)
                }
            }
            if !self.session.isRunning { self.session.startRunning() }
            DispatchQueue.main.async { self.unavailable = nil; self.isReady = true }
            if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                AVCaptureDevice.requestAccess(for: .audio) { granted in
                    if granted {
                        self.configureAndRun()
                    } else {
                        DispatchQueue.main.async { self.recordsWithoutSound = true }
                    }
                }
            }
        }
    }

    /// Portrait, upright, selfie-mirrored for the front camera. Both cameras
    /// use a 90° rotation in portrait (the front sensor needs the same angle;
    /// mirroring is what differs). Mirroring is set before rotation.
    /// Call this only while the session is stopped (see configureAndRun):
    /// the video data output physically rotates its buffers, and that rotation
    /// is baked into the capture render pipeline when the session starts, so
    /// setting it while the session is running leaves the old camera's
    /// rotation in place and the new camera's preview comes out sideways.
    nonisolated static func orient(_ connection: AVCaptureConnection, position: AVCaptureDevice.Position) {
        if connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = position == .front
        }
        if connection.isVideoRotationAngleSupported(90) { connection.videoRotationAngle = 90 }
    }

    // MARK: Frames

    nonisolated func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pixels = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let (filterID, effect, backdrop, effectSpec, effectIntensity, faceTracking, specSegmentation, segmentationBackdrop) = lock.withLock {
            (self.filterID, self.effect, self.backdrop, self.effectSpec, self.effectIntensity, self.faceTrackingOverride, self.specSegmentation, self.segmentationBackdrop)
        }
        var image = CIImage(cvPixelBuffer: pixels)
        let extent = image.extent
        frameIndex &+= 1

        // Cover-fit a source image into the frame extent (backdrop and
        // segmentation-replace backgrounds share the maths).
        func cover(_ source: CIImage) -> CIImage {
            let s = max(extent.width / source.extent.width, extent.height / source.extent.height)
            let scaled = source.transformed(by: CGAffineTransform(scaleX: s, y: s))
            return scaled.transformed(by: CGAffineTransform(
                translationX: (extent.width - scaled.extent.width) / 2 - scaled.extent.minX,
                y: (extent.height - scaled.extent.height) / 2 - scaled.extent.minY
            )).cropped(to: extent)
        }

        if effect.needsSegmentation || specSegmentation != nil {
            let request = VNGeneratePersonSegmentationRequest()
            request.qualityLevel = .balanced
            request.outputPixelFormat = kCVPixelFormatType_OneComponent8
            let handler = VNImageRequestHandler(cvPixelBuffer: pixels, orientation: .up)
            if (try? handler.perform([request])) != nil, let maskBuffer = request.results?.first?.pixelBuffer {
                var mask = CIImage(cvPixelBuffer: maskBuffer)
                mask = mask.transformed(by: CGAffineTransform(scaleX: extent.width / mask.extent.width, y: extent.height / mask.extent.height))
                let background: CIImage
                if let specSegmentation {
                    // Stage 2 spec segmentation: replace uses the
                    // downloaded backdrop once it has arrived; until
                    // then (and for blur) the background is the blurred
                    // frame — a real effect in both cases, applied to
                    // the captured still as well as the preview.
                    if specSegmentation.background == .replace, let segmentationBackdrop {
                        background = cover(segmentationBackdrop)
                    } else {
                        background = image.clampedToExtent().applyingGaussianBlur(sigma: 22).cropped(to: extent)
                    }
                } else if effect == .greenScreen, let backdrop {
                    background = cover(backdrop)
                } else if effect == .greenScreen {
                    background = CIImage(color: CIColor(red: 0.2, green: 0.85, blue: 0.45)).cropped(to: extent)
                } else {
                    background = image.clampedToExtent().applyingGaussianBlur(sigma: 22).cropped(to: extent)
                }
                image = image.applyingFilter("CIBlendWithMask", parameters: [
                    kCIInputBackgroundImageKey: background,
                    kCIInputMaskImageKey: mask,
                ])
            }
        } else if effect == .beauty {
            let smooth = image.clampedToExtent().applyingGaussianBlur(sigma: 5).cropped(to: extent)
                .applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0.45)])
            image = smooth.composited(over: image)
                .applyingFilter("CIColorControls", parameters: [kCIInputBrightnessKey: 0.02, kCIInputSaturationKey: 1.05])
        }

        if effect.needsFaces || faceTracking, frameIndex % 3 == 0 {
            let request = VNDetectFaceRectanglesRequest()
            let handler = VNImageRequestHandler(cvPixelBuffer: pixels, orientation: .up)
            if (try? handler.perform([request])) != nil {
                let rects = (request.results ?? []).prefix(3).map { face -> CGRect in
                    let b = face.boundingBox
                    return CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height)
                }
                lastFaces = Array(rects)
                let snapshot = lastFaces
                DispatchQueue.main.async { self.faces = snapshot }
            }
        }

        image = StoryFilterEngine.ciApply(filterID, to: image).cropped(to: extent)
        // P9 Stage 1: spec pipeline (server effects, spec-driven
        // built-ins), then the strength blend over the original frame.
        if let spec = effectSpec {
            image = CameraEffectSpecRenderer.apply(spec, to: image).cropped(to: extent)
        }
        if effectIntensity < 0.99 {
            let original = CIImage(cvPixelBuffer: pixels)
            image = CameraEffectPipeline.blend(image, over: original, strength: effectIntensity).cropped(to: extent)
        }
        guard let cg = ciContext.createCGImage(image, from: extent) else { return }
        DispatchQueue.main.async { self.frame = cg }
    }
}

/// Face-tracked decorations, positioned for an aspect-fill frame inside any container.
struct StoryFaceDecorations: View {
    var faces: [CGRect]
    var effect: StoryCameraEffect
    var frameSize: CGSize
    /// P9 Stage 1: a future Forge face effect draws its glyph
    /// instead of a built-in decoration. Nil for built-in effects.
    var overlayGlyph: String? = nil
    var overlayScale: Double = 1

    var body: some View {
        GeometryReader { geo in
            let fw = max(frameSize.width, 1), fh = max(frameSize.height, 1)
            let s = max(geo.size.width / fw, geo.size.height / fh)
            let dx = (geo.size.width - fw * s) / 2, dy = (geo.size.height - fh * s) / 2
            ForEach(Array(faces.enumerated()), id: \.offset) { _, r in
                let rect = CGRect(x: dx + r.minX * fw * s, y: dy + r.minY * fh * s, width: r.width * fw * s, height: r.height * fh * s)
                decoration(in: rect)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func decoration(in rect: CGRect) -> some View {
        if let overlayGlyph {
            Text(overlayGlyph)
                .font(.system(size: rect.width * 0.7 * overlayScale))
                .position(x: rect.midX, y: rect.minY - rect.width * 0.28 * overlayScale)
        } else {
        switch effect {
        case .glasses:
            Text("🕶️").font(.system(size: rect.width * 0.78)).position(x: rect.midX, y: rect.minY + rect.height * 0.40)
        case .crown:
            Text("👑").font(.system(size: rect.width * 0.7)).position(x: rect.midX, y: rect.minY - rect.width * 0.28)
        case .bear:
            Text("🐻").font(.system(size: rect.width * 1.25)).position(x: rect.midX, y: rect.midY)
        case .hearts:
            ZStack {
                Text("💕").font(.system(size: rect.width * 0.34)).position(x: rect.minX, y: rect.minY - rect.width * 0.1)
                Text("💖").font(.system(size: rect.width * 0.28)).position(x: rect.maxX, y: rect.minY)
                Text("💗").font(.system(size: rect.width * 0.22)).position(x: rect.midX, y: rect.minY - rect.width * 0.32)
            }
        case .moliboo:
            ModulaMascotSticker(kind: .pip, size: max(rect.width * 0.7, 40))
                .position(x: rect.maxX + rect.width * 0.32, y: rect.midY + rect.height * 0.2)
        default:
            EmptyView()
        }
        }
    }
}

/// What a still capture flattens: the processed frame plus face decorations, at frame resolution.
struct StoryCameraStill: View {
    let frame: CGImage
    var faces: [CGRect]
    var effect: StoryCameraEffect
    var overlayGlyph: String? = nil
    var overlayScale: Double = 1

    var body: some View {
        let size = CGSize(width: frame.width, height: frame.height)
        ZStack {
            Image(decorative: frame, scale: 1).resizable()
            if effect.needsFaces || overlayGlyph != nil { StoryFaceDecorations(faces: faces, effect: effect, frameSize: size, overlayGlyph: overlayGlyph, overlayScale: overlayScale) }
        }
        .frame(width: size.width, height: size.height)
    }
}

/// Full-bleed capture surface: modes, filter carousel around the shutter, effects, timer, flash, flip, zoom.
struct StoryCaptureStage: View {
    var canVideo: Bool
    @Binding var libraryItems: [PhotosPickerItem]
    var onPhoto: (UIImage) -> Void
    var onVideo: (URL) -> Void
    var onText: () -> Void
    var onLayout: () -> Void
    var onClose: () -> Void
    /// Restricts the mode list (e.g. the post composer only offers Photo / Video).
    var allowedModes: [StoryCaptureMode]? = nil

    @StateObject private var engine = StoryCameraEngine()
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var mode: StoryCaptureMode = .photo
    @State private var filterID: String? = "none"
    @State private var effect: StoryCameraEffect = .none
    // P9 Stage 1: the effect the browser / quick pickers selected.
    // It is the single source of truth — the filter carousel, the
    // effects tray and the browser all write it, and onChange drives
    // the engine from it.
    @State private var selectedEffect: CameraEffect = .none
    @State private var effectIntensity: Double = 1
    @State private var showsEffectBrowser = false
    @State private var effectsStore: CameraEffectStore?
    @State private var showsEffects = false
    @State private var flashOn = false
    @State private var timerSeconds = 0
    @State private var countdown: Int?
    @State private var countdownTask: Task<Void, Never>?
    @State private var screenFlash = false
    @State private var holdTask: Task<Void, Never>?
    @State private var pressing = false
    @State private var holdRecording = false
    @State private var zoomBase: CGFloat = 1
    @State private var pinchBase: CGFloat?
    @State private var backdropItems: [PhotosPickerItem] = []
    // In-app PhotoKit library (replaces the system picker)
    @StateObject private var library = ModulaPhotoLibraryModel(includeVideos: true)
    @State private var showsLibrary = false
    @State private var librarySelection: [String] = []
    @State private var loadingLibrary = false
    // Multi-clip video
    @State private var clips: [StoryClip] = []
    @State private var speed: StoryClipSpeed = .normal
    @State private var merging = false
    // AR world stickers
    @StateObject private var ar = StoryARController()
    // P9 Stage 2: the ARKit session for an anchor-bearing effect.
    @StateObject private var arEffect = CameraAREffectController()
    @State private var arEffectActive = false
    @State private var arSticker = "✨"
    private static let arStickers = ["✨", "💜", "🔥", "🎉", "🌟", "🦋", "🍕", "👑", "🫧", "😍"]
    private var clipsTotal: Double { clips.reduce(0) { $0 + $1.seconds / $1.speed } }

    /// True while an anchor-bearing Stage 2 effect is selected: the
    /// ARKit session is the camera, and only Photo mode is offered —
    /// recorded video taps the raw capture session, so the props
    /// would be missing from the output.
    private var usesAREffect: Bool { selectedEffect.usesARSession }

    private var modes: [StoryCaptureMode] {
        (allowedModes ?? StoryCaptureMode.allCases).filter { item in
            if usesAREffect, item != .photo { return false }
            if item == .video, !canVideo { return false }
            if item == .ar, !StoryARController.isSupported { return false }
            return true
        }
    }
    private var accent: Color { app.appearance.liveAccent }
    /// System Reduce Motion or Modula's Extra motion reduction: no
    /// travel, scale, spin or forced scroll animation in this camera.
    /// Direct gestures under the finger and the recording progress
    /// itself stay functional.
    private var motion: ModulaMotionPolicy { .current(systemReduceMotion: reduceMotion) }

    /// Glyph a Forge face effect draws over detected faces.
    /// Built-in face effects use their own decorations, so this is
    /// nil for them.
    private var faceOverlayGlyph: String? {
        selectedEffect.isForgeFace ? selectedEffect.faceOverlayGlyph : nil
    }

    /// Push the selected effect into the engine: filter look, camera
    /// mode, spec, strength and face tracking. Idempotent —
    /// called from onChange(selectedEffect) and from the quick
    /// pickers, which also write the state it reads.
    private func applySelectedEffect() {
        let effect = selectedEffect
        if filterID != effect.filterID { filterID = effect.filterID }
        let cameraEffect = effect.cameraEffect ?? .none
        if self.effect != cameraEffect { self.effect = cameraEffect }
        engine.set(filter: effect.filterID ?? "none")
        engine.set(effect: cameraEffect)
        engine.set(spec: effect.spec)
        engine.set(intensity: effectIntensity)
        engine.set(faceTracking: effect.isForgeFace)
        // Stage 2 session hand-off: an anchor effect stops the
        // capture engine and runs ARKit instead; leaving one restarts
        // the engine. A segmentation replace background is downloaded
        // (verified, size-capped) and handed to the engine.
        let wasAR = arEffectActive
        arEffectActive = effect.usesARSession
        if effect.usesARSession {
            if mode != .photo { mode = .photo }
            engine.stop()
            Task { await arEffect.prepare(effect: effect) }
        } else {
            arEffect.stop()
            if wasAR { engine.start() }
        }
        if let segmentation = effect.spec?.tracking?.segmentation,
           segmentation.background == .replace,
           let assetUrl = segmentation.assetUrl,
           let sizeBytes = segmentation.assetSizeBytes {
            Task {
                if let image = try? await CameraARAssetLoader.loadImage(from: assetUrl, declaredSizeBytes: sizeBytes) {
                    engine.set(segmentationBackdrop: image)
                }
            }
        } else {
            engine.set(segmentationBackdrop: nil)
        }
    }
    private var recordLimit: Double {
        switch mode {
        case .boomerang: 1.5
        case .video: max(60 - clips.reduce(0) { $0 + $1.seconds }, 1)
        default: 60
        }
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if usesAREffect {
                if let message = arEffect.loadError {
                    notice(message, symbol: "arkit", settings: false)
                        .ignoresSafeArea()
                } else {
                    CameraAREffectView(controller: arEffect)
                        .ignoresSafeArea()
                }
            } else if mode == .ar {
                StoryARView(controller: ar)
                    .ignoresSafeArea()
            } else {
                preview
                    .ignoresSafeArea()
                    .gesture(pinchGesture)
                    .gesture(swipeFilterGesture)
            }
            if merging {
                ProgressView("Joining clips…").tint(.white).foregroundStyle(.white)
                    .padding(18).modulaGlass(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            if screenFlash { Color.white.ignoresSafeArea().transition(.opacity) }
            if let countdown {
                Text("\(countdown)")
                    .font(.system(size: 110, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.45), radius: 14)
                    .contentTransition(motion.isReduced ? .identity : .numericText(countsDown: true))
                    .accessibilityLabel("Capturing in \(countdown)")
            }
            chrome
        }
        .onAppear {
            engine.start()
            engine.set(filter: filterID ?? "none")
            if effectsStore == nil { effectsStore = CameraEffectStore(client: app.client) }
            Task {
                await effectsStore?.loadIfNeeded()
                await effectsStore?.loadThumbnailsIfNeeded()
            }
        }
        .onDisappear { countdownTask?.cancel(); holdTask?.cancel(); engine.stop(); arEffect.stop() }
        .onChange(of: filterID) { _, id in
            engine.set(filter: id ?? "none")
            HapticEngine.shared.play(.selection)
        }
        .onChange(of: effect) { _, value in engine.set(effect: value) }
        .onChange(of: selectedEffect) { _, _ in applySelectedEffect() }
        .onChange(of: effectIntensity) { _, value in engine.set(intensity: value) }
        .onChange(of: engine.finishedVideo) { _, url in
            guard let url else { return }
            engine.finishedVideo = nil
            if mode == .video {
                withAnimation(motion.animation(.snappy)) { clips.append(StoryClip(url: url, seconds: max(engine.recordedSeconds, 0.2), speed: speed.rawValue)) }
                HapticEngine.shared.play(.selection)
            } else if mode == .boomerang {
                Task {
                    let looped = (try? await StoryBoomerang.make(from: url)) ?? url
                    onVideo(looped)
                }
            } else {
                onVideo(url)
            }
        }
        .onChange(of: mode) { old, new in
            if usesAREffect { return }
            if new == .ar { engine.stop() } else if old == .ar { engine.start() }
        }
        .onChange(of: backdropItems) { _, items in
            guard let item = items.first else { return }
            backdropItems = []
            Task {
                if let data = try? await item.loadTransferable(type: Data.self),
                   let image = await StoryPhotoDecoder.decode(data, maxPixel: 1920) {
                    engine.set(backdrop: image)
                }
            }
        }
        .sheet(isPresented: $showsLibrary) {
            Group {
                // Shared-sheet step 5.
                ModulaSheet(sizing: .full) {
                    NavigationStack {
                        ModulaPhotoGrid(
                            model: library,
                            selection: $librarySelection,
                            maxSelection: 1,
                            accent: accent,
                            showsCameraTile: false,
                            allowsVideo: canVideo,
                            onVideoBlocked: { app.navigation.flash("Video stories are coming soon — pick a photo", symbol: "video.slash") },
                            onAdd: { pickLibrary() }
                        )
                        .padding(.horizontal, 2)
                        .navigationTitle("Library")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { showsLibrary = false } } }
                        .overlay { if loadingLibrary { ProgressView() } }
                    }
                }
            }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $showsEffectBrowser) {
            if let store = effectsStore {
                CameraEffectBrowser(
                    store: store,
                    selectedID: selectedEffect.id,
                    intensity: $effectIntensity,
                    onSelect: { effect in
                        effectIntensity = effect.defaultIntensity
                        selectedEffect = effect
                    }
                )
            }
        }
        .animation(motion.animation(.snappy(duration: 0.22)), value: showsEffects)
        .animation(motion.animation(.snappy(duration: 0.2)), value: engine.isRecording)
        .accessibilityIdentifier("story.camera")
    }

    // MARK: Preview

    @ViewBuilder
    private var preview: some View {
        if engine.denied {
            notice("Camera access is off", symbol: "camera.fill", settings: true)
        } else if let message = engine.unavailable {
            notice(message, symbol: "camera", settings: false)
        } else if let frame = engine.frame {
            GeometryReader { geo in
                ZStack {
                    Image(decorative: frame, scale: 1)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                    if effect.needsFaces || selectedEffect.isForgeFace {
                        StoryFaceDecorations(faces: engine.faces, effect: effect, frameSize: CGSize(width: frame.width, height: frame.height), overlayGlyph: faceOverlayGlyph, overlayScale: 1)
                    }
                }
            }
        } else {
            ProgressView().tint(.white).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func notice(_ title: String, symbol: String, settings: Bool) -> some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.title)
            Text(title).font(.subheadline).multilineTextAlignment(.center)
            if settings {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: StoryCameraLayout.minimumControl)
                .contentShape(Rectangle())
            }
        }
        .foregroundStyle(.white.opacity(0.8))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Chrome

    private var chrome: some View {
        VStack(spacing: 0) {
            topBar
                .padding(.horizontal, 14)
                .padding(.top, 6)
                .padding(.bottom, 24)
                .background(alignment: .top) { scrim(top: true) }
            if mode == .video, !clips.isEmpty || engine.isRecording {
                segmentBar.padding(.horizontal, 14).padding(.bottom, 8)
            }
            if engine.recordsWithoutSound, canVideo, mode == .photo || mode == .video || mode == .handsFree {
                Label(StoryCameraAudioTruth.withoutSoundMessage, systemImage: "mic.slash.fill")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(Color.black.opacity(0.62), in: Capsule())
                    .padding(.horizontal, 14)
                    .padding(.bottom, 8)
                    .accessibilityIdentifier("story.camera.withoutSound")
            }
            HStack(alignment: .top) {
                leftRail
                Spacer()
            }
            .padding(.leading, 12)
            .padding(.top, 4)
            Spacer(minLength: 0)
            if showsEffects, mode != .ar { effectsTray.transition(motion.transition(.move(edge: .bottom).combined(with: .opacity))) }
            if mode == .video { speedRow.padding(.bottom, 6) }
            if mode == .ar { arStickerRow.padding(.bottom, 6) }
            bottomControls
                .padding(.top, 28)
                .background(alignment: .bottom) { scrim(top: false) }
        }
    }

    private func scrim(top: Bool) -> some View {
        LinearGradient(
            colors: top ? [.black.opacity(0.5), .clear] : [.clear, .black.opacity(0.55)],
            startPoint: .top, endPoint: .bottom
        )
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            circle("xmark", label: "Close", id: "story.camera.close", action: onClose)
            Spacer()
            if engine.isRecording {
                Label(Duration.seconds(engine.recordedSeconds).formatted(.time(pattern: .minuteSecond)), systemImage: "record.circle")
                    .font(.caption.monospacedDigit().weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10).frame(height: 30)
                    .background(.red, in: Capsule())
            } else if engine.zoom > 1.05 {
                Text(String(format: "%.1f×", engine.zoom))
                    .font(.caption.monospacedDigit().weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10).frame(height: 30)
                    .modulaGlass(in: Capsule())
            }
            Spacer()
            ModulaGlassGroup(spacing: 8) {
                HStack(spacing: 8) {
                    circle(flashOn ? "bolt.fill" : "bolt.slash.fill", label: flashOn ? "Flash on" : "Flash off", id: "story.camera.flash") {
                        flashOn.toggle()
                        HapticEngine.shared.play(.selection)
                    }
                    circle(timerSeconds == 0 ? "timer" : "\(timerSeconds).circle", label: timerSeconds == 0 ? "Timer off" : "Timer \(timerSeconds) seconds", id: "story.camera.timer") {
                        timerSeconds = timerSeconds == 0 ? 3 : (timerSeconds == 3 ? 10 : 0)
                        HapticEngine.shared.play(.selection)
                    }
                    .disabled(engine.isRecording || countdown != nil)
                    circle("arrow.triangle.2.circlepath.camera", label: "Flip camera", id: "story.camera.flip") {
                        engine.flip()
                        HapticEngine.shared.play(.selection)
                    }
                    .disabled(engine.isRecording)
                }
            }
        }
    }

    /// Recorded segments as proportional capsules (60 s budget), plus the live one.
    private var segmentBar: some View {
        GeometryReader { geo in
            let w = geo.size.width
            HStack(spacing: 3) {
                ForEach(clips) { clip in
                    Capsule().fill(accent)
                        .frame(width: max(w * clip.seconds / 60 - 3, 4))
                        .overlay {
                            if clip.speed != 1 {
                                Text(StoryClipSpeed(rawValue: clip.speed)?.title ?? "")
                                    .font(.system(size: 7, weight: .heavy)).foregroundStyle(.white)
                            }
                        }
                }
                if engine.isRecording {
                    Capsule().fill(.red).frame(width: max(w * engine.recordedSeconds / 60, 4))
                }
                Spacer(minLength: 0)
            }
            .frame(height: 8)
            .background(Capsule().fill(.white.opacity(0.25)))
        }
        .frame(height: 8)
        .accessibilityElement()
        .accessibilityLabel(clips.count == 1 ? "1 clip recorded" : "\(clips.count) clips recorded")
    }

    private func undoClip() {
        guard let last = clips.last else { return }
        withAnimation(motion.animation(.snappy)) { _ = clips.removeLast() }
        try? FileManager.default.removeItem(at: last.url)
        HapticEngine.shared.play(.selection)
    }

    private func finishClips() {
        guard !clips.isEmpty, !merging else { return }
        merging = true
        let current = clips
        Task {
            defer { merging = false }
            do {
                let url = try await StoryClipMerger.merge(current)
                clips = []
                onVideo(url)
            } catch {
                app.navigation.flash("Couldn’t join those clips", symbol: "exclamationmark.triangle")
                HapticEngine.shared.play(.failure)
            }
        }
    }

    private var speedRow: some View {
        // Local 44 pt controls: the shared compact segmented control
        // rests below 44 pt outside accessibility text sizes, and a
        // camera control people reach for one-handed should not.
        HStack(spacing: 4) {
            ForEach(StoryClipSpeed.allCases) { item in
                let selected = speed == item
                Button {
                    speed = item
                    HapticEngine.shared.play(.selection)
                } label: {
                    Text(item.title)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(selected ? Color.black : Color.white)
                        .frame(minWidth: StoryCameraLayout.minimumControl, minHeight: StoryCameraLayout.minimumControl)
                        .background(selected ? Color.white : Color.white.opacity(0.14), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clip speed \(item.title)")
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("story.camera.speed.\(item.title)")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Clip speed")
        .disabled(engine.isRecording)
    }

    private var arStickerRow: some View {
        // One sticker tray: hint + emoji row + Clear in a single glass panel above the mode bar.
        VStack(alignment: .leading, spacing: 8) {
            Text(ar.placed == 0 ? "Tap a surface to place a sticker" : "Move around — stickers stay put")
                .font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.9))
                .padding(.horizontal, 14)
        HStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Self.arStickers, id: \.self) { emoji in
                        Button {
                            arSticker = emoji
                            ar.sticker = emoji
                            HapticEngine.shared.play(.selection)
                        } label: {
                            Text(emoji).font(.system(size: 26))
                                .frame(width: 46, height: 46)
                                .modulaGlass(in: Circle())
                                .overlay(Circle().strokeBorder(arSticker == emoji ? Color.white : .clear, lineWidth: 2.5))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 14)
            }
            .modulaHorizontalRail()
            if ar.placed > 0 {
                Button("Clear") { ar.clear(); HapticEngine.shared.play(.selection) }
                    .font(.footnote.weight(.semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 12).frame(minHeight: StoryCameraLayout.minimumControl)
                    .modulaGlass(in: Capsule(), interactive: true)
                    .padding(.trailing, 14)
            }
        }
        }
        .padding(.vertical, 10)
        .background(Color.black.opacity(0.28), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .modulaGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous), interactive: false)
        .padding(.horizontal, 10)
    }

    private var leftRail: some View {
        VStack(alignment: .leading, spacing: 12) {
            if allowedModes?.contains(.text) ?? true { railItem("textformat", "Create") { onText() } }
            railItem("face.smiling", "Effects", active: showsEffects || effect != .none) { showsEffects.toggle() }
            if allowedModes?.contains(.layout) ?? true { railItem("rectangle.split.2x2", "Layout") { onLayout() } }
            railItem("plus.magnifyingglass", "Zoom 2×", active: engine.zoom > 1.5) {
                engine.setZoom(engine.zoom > 1.5 ? 1 : 2)
            }
        }
    }

    private func railItem(_ symbol: String, _ title: String, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button {
            action()
            HapticEngine.shared.play(.selection)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(active ? Color.black : Color.white)
                    .frame(width: StoryCameraLayout.minimumControl, height: StoryCameraLayout.minimumControl)
                    .background { if active { Circle().fill(.white) } }
                    .modulaGlass(in: Circle())
                Text(title)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.6), radius: 3, y: 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(ModulaPressStyle(scale: 0.94, haptic: nil))
        .accessibilityLabel(title)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func circle(_ symbol: String, label: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .contentTransition(motion.symbolContentTransition)
                .frame(width: StoryCameraLayout.minimumControl, height: StoryCameraLayout.minimumControl)
                .modulaGlass(in: Circle(), interactive: true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }

    private var effectsTray: some View {
        VStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(StoryCameraEffect.allCases) { item in
                        Button {
                            effect = item
                            effectIntensity = 1
                            selectedEffect = CameraEffect.builtInPack().first { $0.cameraEffect == item } ?? .none
                            HapticEngine.shared.play(.selection)
                        } label: {
                            VStack(spacing: 4) {
                                Text(item.glyph)
                                    .font(.system(size: 26))
                                    .frame(width: 54, height: 54)
                                    .modulaGlass(in: Circle())
                                    .overlay(Circle().strokeBorder(effect == item ? Color.white : .clear, lineWidth: 2.5))
                                Text(item.title)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .shadow(color: .black.opacity(0.6), radius: 2)
                            }
                        }
                        .buttonStyle(ModulaPressStyle(scale: 0.92, haptic: nil))
                        .accessibilityLabel("\(item.title) effect")
                        .accessibilityAddTraits(effect == item ? .isSelected : [])
                    }
                    Button {
                        showsEffectBrowser = true
                        HapticEngine.shared.play(.selection)
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 22, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 54, height: 54)
                                .modulaGlass(in: Circle())
                            Text("Browse")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.white)
                                .shadow(color: .black.opacity(0.6), radius: 2)
                        }
                    }
                    .buttonStyle(ModulaPressStyle(scale: 0.92, haptic: nil))
                    .accessibilityLabel("Browse all effects")
                    .accessibilityIdentifier("story.camera.effects.browse")
                }
                .padding(.horizontal, 16)
            }
            .modulaHorizontalRail()
            if effect == .greenScreen {
                PhotosPicker(selection: $backdropItems, maxSelectionCount: 1, matching: .images) {
                    Label("Choose backdrop", systemImage: "photo")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14).frame(minHeight: StoryCameraLayout.minimumControl)
                }
                .buttonStyle(.plain)
                // Glass on the picker itself: its label closure is nonisolated (Debug strict concurrency).
                .modulaGlass(in: Capsule(), interactive: false)
            }
        }
        .padding(.bottom, 6)
    }

    private var bottomControls: some View {
        VStack(spacing: 14) {
            ZStack {
                if mode == .photo || mode == .handsFree || mode == .boomerang || (mode == .video && clips.isEmpty && !engine.isRecording) {
                    filterCarousel
                }
                shutter
            }
            .frame(height: 96)

            HStack(alignment: .center) {
                if mode == .video, !clips.isEmpty {
                    Button { undoClip() } label: {
                        Image(systemName: "arrow.uturn.backward")
                            .font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .modulaGlass(in: Circle(), interactive: true)
                    }
                    .buttonStyle(.plain)
                    .disabled(engine.isRecording || merging)
                    .accessibilityLabel("Undo last clip")
                } else {
                Button {
                    showsLibrary = true
                    HapticEngine.shared.play(.selection)
                } label: {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .modulaGlass(in: RoundedRectangle(cornerRadius: 12, style: .continuous), interactive: true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Photo library")
                .accessibilityIdentifier("story.create.library")
                }
                modePicker
                if mode == .video, !clips.isEmpty {
                    Button { finishClips() } label: {
                        Image(systemName: "checkmark")
                            .font(.system(size: 17, weight: .bold))
                            .frame(width: 44, height: 44)
                            .modulaPrimaryCTA(in: Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(engine.isRecording || merging)
                    .accessibilityLabel(clips.count == 1 ? "Done, use 1 clip" : "Done, use \(clips.count) clips")
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 8)
        }
    }

    /// Capture modes, iOS Camera style: full-word labels that scroll, the active one centred and
    /// bold. Nothing is cut off; the edges fade instead.
    private var modePicker: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 18) {
                    ForEach(modes, id: \.self) { item in
                        let on = item == mode
                        Button { select(item) } label: {
                            Text(item.rawValue.uppercased())
                                .font(.system(size: 13, weight: on ? .bold : .semibold))
                                .kerning(0.6)
                                .foregroundStyle(on ? Color.black : Color.white.opacity(0.75))
                                .fixedSize()
                                .padding(.horizontal, on ? 12 : 2)
                                .frame(minWidth: StoryCameraLayout.minimumControl, minHeight: StoryCameraLayout.minimumControl)
                                .background { if on { Capsule().fill(.white).frame(height: 30) } }
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .id(item)
                        .accessibilityLabel(item.rawValue)
                        .accessibilityAddTraits(on ? .isSelected : [])
                        .accessibilityIdentifier("story.camera.mode.\(item.rawValue)")
                    }
                }
                .padding(.horizontal, 120)
                .animation(motion.animation(.spring(response: 0.32, dampingFraction: 0.8)), value: mode)
            }
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.16),
                                         .init(color: .black, location: 0.84), .init(color: .clear, location: 1)],
                                 startPoint: .leading, endPoint: .trailing))
            .onAppear { proxy.scrollTo(mode, anchor: .center) }
            .onChange(of: mode) { _, next in withAnimation(motion.animation(.spring(response: 0.35, dampingFraction: 0.85))) { proxy.scrollTo(next, anchor: .center) } }
        }
        .frame(minHeight: StoryCameraLayout.minimumControl)
        .frame(maxWidth: .infinity)
        .disabled(engine.isRecording || countdown != nil || !clips.isEmpty)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Capture mode")
    }

    private func pickLibrary() {
        guard let id = librarySelection.first,
              let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else { return }
        loadingLibrary = true
        Task {
            defer { loadingLibrary = false; librarySelection = [] }
            if asset.mediaType == .video {
                if let url = await library.videoFile(asset) { showsLibrary = false; onVideo(url) }
            } else if let image = await library.fullImage(asset) {
                showsLibrary = false
                onPhoto(image)
            }
        }
    }

    private func select(_ item: StoryCaptureMode) {
        HapticEngine.shared.play(.selection)
        switch item {
        case .text: onText()
        case .layout: onLayout()
        default: withAnimation(motion.animation(.snappy(duration: 0.2))) { mode = item }
        }
    }

    /// Instagram-style: filters scroll *through* the shutter ring; the centred one is live.
    private var filterCarousel: some View {
        GeometryReader { geo in
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 14) {
                    ForEach(StoryFilter.catalog) { item in
                        Circle()
                            .fill(filterTint(item.id))
                            .overlay {
                                // "None" sits inside the shutter ring: no glyph there.
                                if item.id != "none" {
                                    Image(systemName: item.systemImage).font(.system(size: 18, weight: .semibold)).foregroundStyle(.white)
                                }
                            }
                            .scaleEffect(motion.isReduced || filterID == item.id ? 1 : 0.86)
                            .animation(motion.animation(.spring(response: 0.3, dampingFraction: 0.7)), value: filterID)
                            .frame(width: 58, height: 58)
                            .overlay(Circle().strokeBorder(.white.opacity(filterID == item.id ? 1 : 0.5), lineWidth: filterID == item.id ? 2.5 : 1))
                            .id(Optional(item.id))
                            .onTapGesture { selectFilter(item.id) }
                            .accessibilityElement()
                            .accessibilityLabel("\(item.title) filter")
                            .accessibilityAddTraits(filterID == item.id ? [.isButton, .isSelected] : [.isButton])
                            .accessibilityAction { selectFilter(item.id) }
                    }
                }
                .scrollTargetLayout()
            }
            .modulaHorizontalRail()
            .contentMargins(.horizontal, max((geo.size.width - 58) / 2, 0), for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $filterID, anchor: .center)
            .frame(height: 96)
            .mask(LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.2), .init(color: .black, location: 0.8), .init(color: .clear, location: 1)], startPoint: .leading, endPoint: .trailing))
        }
        .overlay(alignment: .top) {
            if let id = filterID, id != "none", let f = StoryFilter.catalog.first(where: { $0.id == id }) {
                Text(f.title)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.6), radius: 2)
                    .offset(y: -20)
            }
        }
    }

    private func selectFilter(_ id: String) {
        withAnimation(motion.animation(.snappy)) {
            filterID = id
            effectIntensity = 1
            selectedEffect = CameraEffect.builtInPack().first { $0.filterID == id } ?? .none
        }
    }

    private func filterTint(_ id: String) -> some ShapeStyle {
        // Stable per filter (String.hashValue is reseeded every launch, so colours jumped around).
        let hue = Double(id.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) % 360 }) / 360
        return id == "none" ? AnyShapeStyle(Color.white.opacity(0.18)) : AnyShapeStyle(Color(hue: hue, saturation: 0.55, brightness: 0.7).opacity(0.8))
    }

    private var shutter: some View {
        let recording = engine.isRecording
        return ZStack {
            Circle().strokeBorder(.white, lineWidth: 5).frame(width: 84, height: 84)
            if mode == .photo && !recording {
                Circle().fill(.white.opacity(pressing ? 0.6 : 0.25)).frame(width: 68, height: 68)
            } else {
                RoundedRectangle(cornerRadius: recording ? 8 : 34, style: .continuous)
                    .fill(.red)
                    .frame(width: recording ? 32 : 68, height: recording ? 32 : 68)
            }
            if recording {
                Circle().trim(from: 0, to: min(engine.recordedSeconds / recordLimit, 1))
                    .stroke(.red, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: 84, height: 84)
            }
        }
        .scaleEffect(pressing && !motion.isReduced ? 1.12 : 1)
        .animation(motion.animation(.spring(response: 0.28, dampingFraction: 0.7)), value: pressing)
        .contentShape(Circle())
        .gesture(shutterGesture)
        .accessibilityElement()
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(recording ? "Stop recording" : (mode == .photo ? (canVideo ? "Take photo, hold to record" : "Take photo") : "Record \(mode.rawValue)"))
        .accessibilityAction { tapShutter() }
        .accessibilityActions {
            if StoryCameraRecordAction.isAvailable(mode: mode, canVideo: canVideo, isRecording: recording, isReady: engine.isReady, countingDown: countdown != nil) {
                Button("Record video") { startAccessibilityRecording() }
            }
        }
        .accessibilityIdentifier("story.camera.shutter")
        .disabled(mode != .ar && !engine.isReady)
    }

    private var shutterGesture: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { value in
                if !pressing {
                    pressing = true
                    zoomBase = engine.zoom
                    if canVideo, mode == .photo || mode == .video, !engine.isRecording, countdown == nil {
                        holdTask = Task { @MainActor in
                            try? await Task.sleep(for: .milliseconds(280))
                            guard !Task.isCancelled, pressing, !engine.isRecording else { return }
                            holdRecording = true
                            engine.startRecording(maxSeconds: 60, torch: flashOn)
                            HapticEngine.shared.play(.lightImpact)
                        }
                    }
                }
                // Slide up on the shutter to zoom (TikTok / Instagram).
                if abs(value.translation.height) > 12 {
                    engine.setZoom(zoomBase * exp(-value.translation.height / 160))
                }
            }
            .onEnded { value in
                pressing = false
                holdTask?.cancel()
                if holdRecording {
                    holdRecording = false
                    engine.stopRecording()
                    return
                }
                if abs(value.translation.height) < 12 { tapShutter() }
            }
    }

    /// VoiceOver cannot hold the shutter, so recording gets its own
    /// named action instead of depending on the hold gesture. The
    /// shutter's default action stops the recording, as a tap does.
    private func startAccessibilityRecording() {
        guard StoryCameraRecordAction.isAvailable(mode: mode, canVideo: canVideo, isRecording: engine.isRecording, isReady: engine.isReady, countingDown: countdown != nil) else { return }
        engine.startRecording(maxSeconds: 60, torch: flashOn)
        HapticEngine.shared.play(.lightImpact)
    }

    private func tapShutter() {
        if countdown != nil {
            countdownTask?.cancel()
            withAnimation(motion.animation(.snappy(duration: 0.2))) { countdown = nil }
            return
        }
        if engine.isRecording {
            engine.stopRecording()
            HapticEngine.shared.play(.lightImpact)
            return
        }
        let delay = mode == .handsFree ? max(timerSeconds, 3) : timerSeconds
        if delay > 0 { startCountdown(delay) } else { fire() }
    }

    private func fire() {
        switch mode {
        case .photo:
            if usesAREffect {
                captureAREffectPhoto()
            } else {
                capturePhoto()
            }
        case .ar:
            if let image = ar.snapshot() {
                HapticEngine.shared.play(.actionConfirmed)
                onPhoto(image)
            }
        case .video, .handsFree, .boomerang:
            guard canVideo else {
                app.navigation.flash("Video stories are coming soon", symbol: "video.slash")
                return
            }
            engine.startRecording(maxSeconds: recordLimit, torch: flashOn)
            HapticEngine.shared.play(.lightImpact)
        default:
            break
        }
    }

    /// Capture for an anchor effect: the ARSCNView snapshot (camera +
    /// rendered props, the exact preview pixels) with the spec's
    /// colour pipeline applied — so the published photo carries the
    /// whole effect, props and grading alike.
    private func captureAREffectPhoto() {
        guard let snapshot = arEffect.snapshot() else { return }
        let effect = selectedEffect
        let intensity = effectIntensity
        Task {
            let processed = await CameraEffectPipeline.apply(effect, intensity: intensity, to: snapshot)
            HapticEngine.shared.play(.actionConfirmed)
            onPhoto(processed)
        }
    }

    private func capturePhoto() {
        let front = engine.position == .front
        if flashOn {
            if front {
                withAnimation(motion.animation(.easeOut(duration: 0.06))) { screenFlash = true }
            } else {
                engine.setTorch(true)
            }
        }
        let wait = flashOn ? 0.28 : 0
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
            defer {
                if flashOn { engine.setTorch(false) }
                withAnimation(motion.animation(.easeIn(duration: 0.25))) { screenFlash = false }
            }
            guard let frame = engine.frame else { return }
            let renderer = ImageRenderer(content: StoryCameraStill(frame: frame, faces: engine.faces, effect: effect, overlayGlyph: faceOverlayGlyph, overlayScale: 1))
            renderer.scale = 1
            renderer.isOpaque = true
            let image = renderer.uiImage ?? UIImage(cgImage: frame)
            HapticEngine.shared.play(.actionConfirmed)
            if !flashOn, !motion.isReduced {
                withAnimation(motion.animation(.easeOut(duration: 0.06))) { screenFlash = true }
            }
            onPhoto(image)
        }
    }

    private func startCountdown(_ seconds: Int) {
        countdownTask?.cancel()
        withAnimation(motion.animation(.snappy(duration: 0.2))) { countdown = seconds }
        countdownTask = Task { @MainActor in
            var left = seconds
            while left > 0 {
                HapticEngine.shared.play(.selection)
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
                left -= 1
                withAnimation(motion.animation(.snappy(duration: 0.2))) { countdown = left > 0 ? left : nil }
            }
            fire()
        }
    }

    // MARK: Gestures

    private var pinchGesture: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                if pinchBase == nil { pinchBase = engine.zoom }
                engine.setZoom((pinchBase ?? 1) * value.magnification)
            }
            .onEnded { _ in pinchBase = nil }
    }

    /// Swipe across the preview to change filter, like Instagram.
    private var swipeFilterGesture: some Gesture {
        DragGesture(minimumDistance: 40)
            .onEnded { value in
                guard abs(value.translation.width) > abs(value.translation.height) * 1.5 else { return }
                let ids = StoryFilter.catalog.map(\.id)
                let i = ids.firstIndex(of: filterID ?? "none") ?? 0
                let next = value.translation.width < 0 ? min(i + 1, ids.count - 1) : max(i - 1, 0)
                withAnimation(motion.animation(.snappy)) {
                    filterID = ids[next]
                    effectIntensity = 1
                    selectedEffect = CameraEffect.builtInPack().first { $0.filterID == ids[next] } ?? .none
                }
            }
    }
}

// MARK: - Subject lift ("sticker from photo") — Vision foreground instance mask

enum StorySubjectLifter {
    static func lift(_ image: UIImage) async -> UIImage? {
        let normalized: UIImage = {
            let maxSide: CGFloat = 1400
            let scale = min(1, maxSide / max(image.size.width, image.size.height))
            let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            let format = UIGraphicsImageRendererFormat.default()
            format.scale = 1
            return UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
        }()
        guard let cg = normalized.cgImage else { return nil }
        return await Task.detached(priority: .userInitiated) { () -> UIImage? in
            let request = VNGenerateForegroundInstanceMaskRequest()
            let handler = VNImageRequestHandler(cgImage: cg, orientation: .up)
            guard (try? handler.perform([request])) != nil, let result = request.results?.first,
                  let buffer = try? result.generateMaskedImage(ofInstances: result.allInstances, from: handler, croppedToInstancesExtent: true)
            else { return nil }
            let ci = CIImage(cvPixelBuffer: buffer)
            guard let out = CIContext().createCGImage(ci, from: ci.extent) else { return nil }
            return UIImage(cgImage: out)
        }.value
    }
}

/// Hex for a SwiftUI colour (used by the eyedropper colour picker).
func storyHexString(_ color: Color) -> String {
    var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
    UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a)
    func c(_ v: CGFloat) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
    return String(format: "#%02X%02X%02X", c(r), c(g), c(b))
}
