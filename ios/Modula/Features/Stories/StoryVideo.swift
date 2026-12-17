import ARKit
import AVFoundation
import CoreImage
import Photos
import SceneKit
import Speech
import SwiftUI
import UIKit

// MARK: - Create Story v4 — video extras (all on device)

/// One recorded segment and the playback speed it should be exported at.
struct StoryClip: Identifiable, Equatable, Sendable {
    let id = UUID()
    let url: URL
    var seconds: Double
    var speed: Double
}

enum StoryClipSpeed: Double, CaseIterable, Identifiable, Sendable {
    case slowest = 0.3, slow = 0.5, normal = 1, fast = 2, fastest = 3
    var id: Double { rawValue }
    var title: String {
        switch self {
        case .slowest: "0.3×"
        case .slow: "0.5×"
        case .normal: "1×"
        case .fast: "2×"
        case .fastest: "3×"
        }
    }
}

enum StoryVideoError: LocalizedError {
    case empty, export
    var errorDescription: String? {
        switch self {
        case .empty: "No clips to join."
        case .export: "Couldn’t finish that video."
        }
    }
}

/// Joins clips into one movie, applying each clip's speed (slow-mo / fast) with `scaleTimeRange`.
enum StoryClipMerger {
    static func merge(_ clips: [StoryClip]) async throws -> URL {
        guard !clips.isEmpty else { throw StoryVideoError.empty }
        if clips.count == 1, clips[0].speed == 1 { return clips[0].url }
        let composition = AVMutableComposition()
        guard let videoTrack = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw StoryVideoError.export }
        let audioTrack = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        var cursor = CMTime.zero
        var transform: CGAffineTransform?
        for clip in clips {
            let asset = AVURLAsset(url: clip.url)
            let duration = try await asset.load(.duration)
            let range = CMTimeRange(start: .zero, duration: duration)
            guard let sourceVideo = try await asset.loadTracks(withMediaType: .video).first else { continue }
            try videoTrack.insertTimeRange(range, of: sourceVideo, at: cursor)
            if transform == nil { transform = try await sourceVideo.load(.preferredTransform) }
            if let sourceAudio = try await asset.loadTracks(withMediaType: .audio).first {
                try? audioTrack?.insertTimeRange(range, of: sourceAudio, at: cursor)
            }
            let scaled = CMTimeMultiplyByFloat64(duration, multiplier: 1 / clip.speed)
            if clip.speed != 1 {
                composition.scaleTimeRange(CMTimeRange(start: cursor, duration: duration), toDuration: scaled)
            }
            cursor = CMTimeAdd(cursor, scaled)
        }
        if let transform { videoTrack.preferredTransform = transform }
        guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else { throw StoryVideoError.export }
        let out = FileManager.default.temporaryDirectory.appending(path: "story-merged-\(UUID().uuidString).mov")
        try await session.export(to: out, as: .mov)
        return out
    }

    /// Detached copy so the reader's small buffer pool never stalls while we hold frames.
    private static func copy(_ source: CVPixelBuffer) -> CVPixelBuffer? {
        var target: CVPixelBuffer?
        CVPixelBufferCreate(nil, CVPixelBufferGetWidth(source), CVPixelBufferGetHeight(source),
                            CVPixelBufferGetPixelFormatType(source), nil, &target)
        guard let target else { return nil }
        CVPixelBufferLockBaseAddress(source, .readOnly)
        CVPixelBufferLockBaseAddress(target, [])
        defer {
            CVPixelBufferUnlockBaseAddress(target, [])
            CVPixelBufferUnlockBaseAddress(source, .readOnly)
        }
        guard let src = CVPixelBufferGetBaseAddress(source), let dst = CVPixelBufferGetBaseAddress(target) else { return nil }
        let srcRow = CVPixelBufferGetBytesPerRow(source), dstRow = CVPixelBufferGetBytesPerRow(target)
        let rows = CVPixelBufferGetHeight(source)
        for row in 0..<rows {
            memcpy(dst + row * dstRow, src + row * srcRow, min(srcRow, dstRow))
        }
        return target
    }
}

// MARK: Captions (on-device Speech)

struct StoryCaption: Identifiable, Equatable, Sendable {
    let id = UUID()
    var text: String
    var start: Double
    var end: Double
}

enum StoryCaptioner {
    private final class Once: @unchecked Sendable {
        private let lock = NSLock()
        private var done = false
        func claim() -> Bool { lock.withLock { if done { return false }; done = true; return true } }
    }

    static func transcribe(_ url: URL) async -> Result<[StoryCaption], StoryCaptionError> {
        let status: SFSpeechRecognizerAuthorizationStatus = await withCheckedContinuation { cont in
            SFSpeechRecognizer.requestAuthorization { cont.resume(returning: $0) }
        }
        guard status == .authorized else { return .failure(.denied) }
        guard let recognizer = SFSpeechRecognizer(locale: Locale.current) ?? SFSpeechRecognizer(),
              recognizer.supportsOnDeviceRecognition else { return .failure(.unsupported) }
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = false
        request.addsPunctuation = true
        let once = Once()
        return await withCheckedContinuation { cont in
            _ = recognizer.recognitionTask(with: request) { result, error in
                if let result, result.isFinal {
                    guard once.claim() else { return }
                    cont.resume(returning: .success(chunks(result.bestTranscription.segments)))
                } else if error != nil {
                    guard once.claim() else { return }
                    cont.resume(returning: .failure(.noSpeech))
                }
            }
        }
    }

    /// Groups words into short, readable caption lines (≤4 words or ≤1.6 s).
    private static func chunks(_ segments: [SFTranscriptionSegment]) -> [StoryCaption] {
        var out: [StoryCaption] = []
        var words: [String] = []
        var start = 0.0, end = 0.0
        for seg in segments {
            if words.isEmpty { start = seg.timestamp }
            words.append(seg.substring)
            end = seg.timestamp + seg.duration
            if words.count >= 4 || end - start > 1.6 {
                out.append(StoryCaption(text: words.joined(separator: " "), start: start, end: end + 0.15))
                words = []
            }
        }
        if !words.isEmpty { out.append(StoryCaption(text: words.joined(separator: " "), start: start, end: end + 0.3)) }
        return out
    }

    /// Detached copy so the reader's small buffer pool never stalls while we hold frames.
    private static func copy(_ source: CVPixelBuffer) -> CVPixelBuffer? {
        var target: CVPixelBuffer?
        CVPixelBufferCreate(nil, CVPixelBufferGetWidth(source), CVPixelBufferGetHeight(source),
                            CVPixelBufferGetPixelFormatType(source), nil, &target)
        guard let target else { return nil }
        CVPixelBufferLockBaseAddress(source, .readOnly)
        CVPixelBufferLockBaseAddress(target, [])
        defer {
            CVPixelBufferUnlockBaseAddress(target, [])
            CVPixelBufferUnlockBaseAddress(source, .readOnly)
        }
        guard let src = CVPixelBufferGetBaseAddress(source), let dst = CVPixelBufferGetBaseAddress(target) else { return nil }
        let srcRow = CVPixelBufferGetBytesPerRow(source), dstRow = CVPixelBufferGetBytesPerRow(target)
        let rows = CVPixelBufferGetHeight(source)
        for row in 0..<rows {
            memcpy(dst + row * dstRow, src + row * srcRow, min(srcRow, dstRow))
        }
        return target
    }
}

enum StoryCaptionError: Error, Sendable {
    case denied, unsupported, noSpeech
    var message: String {
        switch self {
        case .denied: "Allow Speech Recognition in Settings to add captions."
        case .unsupported: "On-device captions aren’t available for this language."
        case .noSpeech: "No speech found in this video."
        }
    }
}

/// CM7 pure preview decisions.
enum StoryLoopingPreviewPolicy {
    /// A looping preview never starts by itself under Reduce Motion;
    /// the person's own Play or Pause choice always wins after that.
    static func isPlaying(reduceMotion: Bool, userChoice: Bool?) -> Bool {
        userChoice ?? !reduceMotion
    }
}

struct StoryCaptionPill: View {
    var text: String
    // Captions are text people have to read, so the pill follows
    // Dynamic Type; the width stays capped at 320 pt so a long caption
    // wraps inside the canvas instead of clipping at its edges.
    @ScaledMetric(relativeTo: .title3) private var fontSize: CGFloat = 20
    var body: some View {
        Text(text)
            .font(.system(size: fontSize, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(Color.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .frame(maxWidth: 320)
    }
}

// MARK: Text animations

enum StoryTextAnimation: String, CaseIterable, Sendable {
    case none, fade, pop, float, pulse
    var title: String { rawValue.capitalized }
    var symbol: String {
        switch self {
        case .none: "textformat"
        case .fade: "circle.lefthalf.filled"
        case .pop: "sparkle"
        case .float: "arrow.up.and.down"
        case .pulse: "waveform.path"
        }
    }

    /// Opacity / scale / y-offset (points) at time `t` seconds — shared by preview and video export.
    func state(at t: Double) -> (alpha: Double, scale: Double, dy: Double) {
        switch self {
        case .none: return (1, 1, 0)
        case .fade:
            let cycle = t.truncatingRemainder(dividingBy: 3)
            return (min(cycle / 0.6, 1), 1, 0)
        case .pop:
            let cycle = t.truncatingRemainder(dividingBy: 3)
            let p = min(cycle / 0.35, 1)
            return (p, 0.4 + 0.6 * (1 - pow(1 - p, 3)) + (p < 1 ? 0 : 0), 0)
        case .float: return (1, 1, sin(t * 2.2) * 8)
        case .pulse: return (1, 1 + 0.07 * sin(t * 5), 0)
        }
    }
}

/// Loops the text animation in the editor (static under Reduce Motion / while baking).
struct StoryTextAnimationModifier: ViewModifier {
    var animation: StoryTextAnimation
    var enabled: Bool
    /// Round 23 speed: the editor's looping text animation stops while the app is not active.
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func body(content: Content) -> some View {
        // Static under Reduce Motion / Extra motion reduction even if
        // a caller forgets to gate `enabled`. The export still renders
        // the animation the author chose; this is only the preview.
        if animation == .none || !enabled || ModulaMotionPolicy.current(systemReduceMotion: reduceMotion).isReduced {
            content
        } else {
            // Speed: capped at 60 fps (each tick re-renders the text layer; 120 Hz doubled the cost in the editor).
            TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: scenePhase != .active)) { context in
                let s = animation.state(at: context.date.timeIntervalSinceReferenceDate)
                content
                    .opacity(s.alpha)
                    .scaleEffect(s.scale)
                    .offset(y: s.dy)
            }
        }
    }
}

// MARK: Looping player for the edit stage

/// Looping editor preview with real Pause and Mute controls.
/// Under Reduce Motion it starts paused rather than looping at the
/// person; Play is their explicit choice. The controls sit in the
/// preview itself because its only caller is the story edit stage.
struct StoryLoopingVideo: View {
    let url: URL
    var onTime: @MainActor @Sendable (Double) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var playChoice: Bool?
    @State private var isMuted = false

    private var motionReduced: Bool {
        ModulaMotionPolicy.current(systemReduceMotion: reduceMotion).isReduced
    }
    private var isPlaying: Bool {
        StoryLoopingPreviewPolicy.isPlaying(reduceMotion: motionReduced, userChoice: playChoice)
    }

    var body: some View {
        StoryLoopingPlayer(url: url, isPlaying: isPlaying && scenePhase == .active, isMuted: isMuted, onTime: onTime)
            .overlay(alignment: .bottomTrailing) {
                HStack(spacing: 8) {
                    control(isPlaying ? "pause.fill" : "play.fill",
                            label: isPlaying ? "Pause preview" : "Play preview",
                            id: "story.video.preview.playPause") {
                        playChoice = !isPlaying
                    }
                    control(isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                            label: isMuted ? "Unmute preview" : "Mute preview",
                            id: "story.video.preview.mute") {
                        isMuted.toggle()
                    }
                }
                .padding(12)
            }
    }

    private func control(_ symbol: String, label: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: StoryCameraLayout.minimumControl, height: StoryCameraLayout.minimumControl)
                .background(Color.black.opacity(0.62), in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityIdentifier(id)
    }
}

private struct StoryLoopingPlayer: UIViewRepresentable {
    let url: URL
    var isPlaying: Bool
    var isMuted: Bool
    var onTime: @MainActor @Sendable (Double) -> Void

    final class PlayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
        var player: AVQueuePlayer?
        var looper: AVPlayerLooper?
        var observer: Any?
        var url: URL?
    }

    func makeUIView(context: Context) -> PlayerView {
        let view = PlayerView()
        view.playerLayer.videoGravity = .resizeAspectFill
        configure(view)
        apply(view)
        return view
    }

    func updateUIView(_ view: PlayerView, context: Context) {
        if view.url != url { configure(view) }
        apply(view)
    }

    static func dismantleUIView(_ view: PlayerView, coordinator: ()) {
        if let observer = view.observer { view.player?.removeTimeObserver(observer) }
        view.player?.pause()
        view.observer = nil
    }

    private func apply(_ view: PlayerView) {
        view.player?.isMuted = isMuted
        if isPlaying {
            view.player?.play()
        } else {
            view.player?.pause()
        }
    }

    private func configure(_ view: PlayerView) {
        if let observer = view.observer { view.player?.removeTimeObserver(observer) }
        let item = AVPlayerItem(url: url)
        let player = AVQueuePlayer()
        view.looper = AVPlayerLooper(player: player, templateItem: item)
        view.player = player
        view.url = url
        view.playerLayer.player = player
        let onTime = self.onTime
        view.observer = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 20), queue: .main) { time in
            MainActor.assumeIsolated { onTime(time.seconds) }
        }
    }
}

// MARK: Export with overlays + captions + animated text burned in

struct StoryAnimatedOverlay: @unchecked Sendable {
    let image: CGImage
    let animation: StoryTextAnimation
    /// Layer centre in canvas points.
    let center: CGPoint
}

struct StoryCaptionOverlay: @unchecked Sendable {
    let image: CGImage
    let start: Double
    let end: Double
}

enum StoryVideoExporter {
    /// `staticOverlay`, animated overlays and captions are rendered at canvas size; the video is aspect-filled into the canvas like the editor shows it.
    static func export(video url: URL, canvas: CGSize, staticOverlay: CGImage?, animated: [StoryAnimatedOverlay], captions: [StoryCaptionOverlay], captionCenterY: CGFloat) async throws -> URL {
        let asset = AVURLAsset(url: url)
        let cw = canvas.width, ch = canvas.height
        let staticBox = staticOverlay.map { UncheckedBox($0) }
        let composition = try await AVMutableVideoComposition.videoComposition(with: asset) { request in
            let source = request.sourceImage
            let extent = source.extent
            // Map canvas points → video pixels (inverse of the editor's aspect-fill).
            let s = max(cw / max(extent.width, 1), ch / max(extent.height, 1))
            let k = 1 / s
            let ox = (extent.width - cw * k) / 2, oy = (extent.height - ch * k) / 2
            func place(_ cg: CGImage, extra: CGAffineTransform = .identity) -> CIImage {
                CIImage(cgImage: cg)
                    .transformed(by: extra)
                    .transformed(by: CGAffineTransform(scaleX: k * cw / CGFloat(cg.width), y: k * ch / CGFloat(cg.height)))
                    .transformed(by: CGAffineTransform(translationX: extent.minX + ox, y: extent.minY + oy))
            }
            var output = source
            if let box = staticBox { output = place(box.value).composited(over: output) }
            let t = request.compositionTime.seconds
            for item in animated {
                let st = item.animation.state(at: t)
                let px = item.center.x / cw * CGFloat(item.image.width)
                let py = (1 - item.center.y / ch) * CGFloat(item.image.height)
                let dy = -st.dy / ch * CGFloat(item.image.height)
                let tf = CGAffineTransform(translationX: -px, y: -py)
                    .concatenating(CGAffineTransform(scaleX: st.scale, y: st.scale))
                    .concatenating(CGAffineTransform(translationX: px, y: py + dy))
                let layer = place(item.image, extra: tf)
                    .applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: st.alpha)])
                output = layer.composited(over: output)
            }
            for caption in captions where t >= caption.start && t <= caption.end {
                output = place(caption.image).composited(over: output)
            }
            request.finish(with: output.cropped(to: extent), context: nil)
        }
        _ = captionCenterY
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetHighestQuality) else { throw StoryVideoError.export }
        session.videoComposition = composition
        let out = FileManager.default.temporaryDirectory.appending(path: "story-export-\(UUID().uuidString).mov")
        try await session.export(to: out, as: .mov)
        return out
    }

    static func saveToPhotos(_ url: URL) async -> Bool {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { return false }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetCreationRequest.forAsset().addResource(with: .video, fileURL: url, options: nil)
            }
            return true
        } catch {
            return false
        }
    }
}

private struct UncheckedBox<T>: @unchecked Sendable { let value: T; init(_ v: T) { value = v } }

// MARK: AR world stickers (ARKit world tracking)

@MainActor
final class StoryARController: ObservableObject {
    weak var view: ARSCNView?
    @Published var placed = 0
    /// The last tap found no surface to stand a sticker on, so
    /// the tray says that instead of a haptic pretending the
    /// tap worked. Cleared by the next sticker that lands.
    @Published var lastTapMissed = false
    var sticker = "✨"

    static var isSupported: Bool { ARWorldTrackingConfiguration.isSupported }

    func snapshot() -> UIImage? { view?.snapshot() }

    func clear() {
        view?.scene.rootNode.childNodes.filter { $0.name == "sticker" }.forEach { $0.removeFromParentNode() }
        placed = 0
        lastTapMissed = false
    }

    @discardableResult
    func place(at point: CGPoint) -> Bool {
        guard let view,
              let query = view.raycastQuery(from: point, allowing: .estimatedPlane, alignment: .any),
              let hit = view.session.raycast(query).first else {
            lastTapMissed = true
            return false
        }
        let image = Self.render(sticker)
        let plane = SCNPlane(width: 0.14, height: 0.14)
        plane.firstMaterial?.diffuse.contents = image
        plane.firstMaterial?.isDoubleSided = true
        plane.firstMaterial?.lightingModel = .constant
        let node = SCNNode(geometry: plane)
        node.name = "sticker"
        node.simdTransform = hit.worldTransform
        node.simdPosition.y += 0.07
        let billboard = SCNBillboardConstraint()
        billboard.freeAxes = .Y
        node.constraints = [billboard]
        view.scene.rootNode.addChildNode(node)
        placed += 1
        lastTapMissed = false
        return true
    }

    private static func render(_ emoji: String) -> UIImage {
        let size = CGSize(width: 256, height: 256)
        return UIGraphicsImageRenderer(size: size).image { _ in
            (emoji as NSString).draw(in: CGRect(origin: CGPoint(x: 8, y: 16), size: size), withAttributes: [.font: UIFont.systemFont(ofSize: 210)])
        }
    }
}

struct StoryARView: UIViewRepresentable {
    @ObservedObject var controller: StoryARController

    func makeUIView(context: Context) -> ARSCNView {
        let view = ARSCNView()
        view.automaticallyUpdatesLighting = true
        controller.view = view
        let config = ARWorldTrackingConfiguration()
        config.planeDetection = [.horizontal, .vertical]
        view.session.run(config)
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped(_:)))
        view.addGestureRecognizer(tap)
        return view
    }

    func updateUIView(_ uiView: ARSCNView, context: Context) {}

    static func dismantleUIView(_ uiView: ARSCNView, coordinator: Coordinator) {
        uiView.session.pause()
    }

    func makeCoordinator() -> Coordinator { Coordinator(controller: controller) }

    @MainActor
    final class Coordinator: NSObject {
        let controller: StoryARController
        init(controller: StoryARController) { self.controller = controller }
        @objc func tapped(_ gesture: UITapGestureRecognizer) {
            guard let view = gesture.view else { return }
            if controller.place(at: gesture.location(in: view)) {
                HapticEngine.shared.play(.selection)
            }
        }
    }
}


// MARK: - Boomerang (forward → reverse, ×3, silent, on device)

enum StoryBoomerang {
    static func make(from url: URL, loops: Int = 3) async throws -> URL {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw StoryVideoError.export }
        let transform = try await track.load(.preferredTransform)
        let size = try await track.load(.naturalSize)

        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        output.alwaysCopiesSampleData = false
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? StoryVideoError.export }
        var frames: [(CVPixelBuffer, CMTime)] = []
        while let sample = output.copyNextSampleBuffer() {
            if let source = CMSampleBufferGetImageBuffer(sample), let buffer = copy(source) {
                frames.append((buffer, CMSampleBufferGetPresentationTimeStamp(sample)))
            }
            if frames.count > 240 { break }
        }
        guard frames.count > 2 else { throw StoryVideoError.export }
        let first = frames[0].1
        let duration = CMTimeSubtract(frames[frames.count - 1].1, first)
        let step = CMTimeMultiplyByRatio(duration, multiplier: 1, divisor: Int32(max(frames.count - 1, 1)))

        let out = FileManager.default.temporaryDirectory.appending(path: "boomerang-\(UUID().uuidString).mov")
        let writer = try AVAssetWriter(outputURL: out, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: size.width,
            AVVideoHeightKey: size.height,
        ])
        input.transform = transform
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: nil)
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? StoryVideoError.export }
        writer.startSession(atSourceTime: .zero)

        // Forward then reverse (dropping the duplicated turn-around frames).
        let order = Array(frames.indices) + Array(frames.indices.reversed().dropFirst().dropLast())
        var time = CMTime.zero
        for _ in 0..<loops {
            for index in order {
                while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
                adaptor.append(frames[index].0, withPresentationTime: time)
                time = CMTimeAdd(time, step)
            }
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw writer.error ?? StoryVideoError.export }
        return out
    }

    /// Detached copy so the reader's small buffer pool never stalls while we hold frames.
    private static func copy(_ source: CVPixelBuffer) -> CVPixelBuffer? {
        var target: CVPixelBuffer?
        CVPixelBufferCreate(nil, CVPixelBufferGetWidth(source), CVPixelBufferGetHeight(source),
                            CVPixelBufferGetPixelFormatType(source), nil, &target)
        guard let target else { return nil }
        CVPixelBufferLockBaseAddress(source, .readOnly)
        CVPixelBufferLockBaseAddress(target, [])
        defer {
            CVPixelBufferUnlockBaseAddress(target, [])
            CVPixelBufferUnlockBaseAddress(source, .readOnly)
        }
        guard let src = CVPixelBufferGetBaseAddress(source), let dst = CVPixelBufferGetBaseAddress(target) else { return nil }
        let srcRow = CVPixelBufferGetBytesPerRow(source), dstRow = CVPixelBufferGetBytesPerRow(target)
        let rows = CVPixelBufferGetHeight(source)
        for row in 0..<rows {
            memcpy(dst + row * dstRow, src + row * srcRow, min(srcRow, dstRow))
        }
        return target
    }
}
