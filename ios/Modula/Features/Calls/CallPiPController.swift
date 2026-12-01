import AVFoundation
import AVKit
import CoreImage
import CoreMedia
import CoreVideo
import Foundation
import ImageIO
import os
import UIKit
@preconcurrency import WebRTC

// MARK: - System Picture in Picture for video calls
//
// Two levels of PiP, both driven from here:
//
// 1. IN-APP: the minimised video call is a floating window (`CallFloatingVideoWindow`
//    in CallViews.swift) the user can drag around while browsing Modula. That window
//    is plain SwiftUI over the existing `RTCMTLVideoView` renderer.
//
// 2. SYSTEM: leaving the Modula app keeps the video call going in iOS Picture in
//    Picture. WebRTC video does not plug into `AVPictureInPictureController`
//    directly, so this file bridges it: `CallPiPVideoRenderer` receives the remote
//    track's frames, rotates them upright, converts them to sample buffers and
//    feeds an `AVSampleBufferDisplayLayer`, which is the PiP controller's content
//    source. No new entitlement or Info.plist change is needed for this: the app
//    already declares the `audio` + `voip` background modes, and PiP itself is not
//    entitlement-gated.
//
// What the system window can and cannot do (platform limits, not bugs):
// - It shows the REMOTE video only. iOS PiP has one video stream; the self-view
//   stays in the app. Tapping the window returns to the full call.
// - Audio keeps flowing through CallKit/WebRTC while PiP is up; ending the call
//   (in the app, from the PiP window's close button, or from CallKit) stops PiP.
// - If the far end turns their camera off, frames stop and PiP drops back to the
//   in-app floating window after ~3s instead of freezing on their last frame.

/// Owns the one system PiP window for the live video call. Main-actor isolated;
/// the only cross-thread piece is `CallPiPVideoRenderer`, which is self-contained.
@MainActor @Observable
final class CallPiPController: NSObject {
    static let shared = CallPiPController()

    /// The system PiP window is on screen. While true the app hides its own
    /// minimised pill / floating window (the system window is the call surface).
    private(set) var isSystemPiPActive = false
    private(set) var isSystemPiPSupported = AVPictureInPictureController.isPictureInPictureSupported()
    /// Last centre of the in-app floating video window, so it survives minimise /
    /// expand cycles instead of jumping back to its default corner.
    var floatingWindowCenter: CGPoint?

    /// Whether the "Pop out" button should be enabled right now: a live video
    /// call with remote video flowing (and not switched to voice-only).
    var canStartSystemPiP: Bool {
        guard isSystemPiPSupported, !isSystemPiPActive,
              let session = CallManager.shared.session,
              session.record.mediaKind == .video,
              CallManager.shared.media?.remoteVideoTrack != nil,
              CallManager.shared.media?.isVoiceOnly != true
        else { return false }
        switch session.phase {
        case .active, .reconnecting: return true
        default: return false
        }
    }

    private var pipController: AVPictureInPictureController?
    private var controllerLayer: AVSampleBufferDisplayLayer?
    private var displayLayer: AVSampleBufferDisplayLayer?
    private var renderer: CallPiPVideoRenderer?
    private var remoteTrack: RTCVideoTrack?
    private var pendingStart = false
    private let pausedLock = OSAllocatedUnfairLock(initialState: false)
    /// Thread-safe: the (nonisolated) PiP playback delegate reads it synchronously.
    nonisolated private var paused: Bool {
        get { pausedLock.withLock { $0 } }
        set { pausedLock.withLock { $0 = newValue } }
    }
    private var restoringToFullScreen = false
    private var stallCheckTask: Task<Void, Never>?
    private var pendingStartTimeout: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []

    override init() {
        super.init()
        // Leaving the app mid-video-call pops the video into system PiP, like
        // FaceTime: the audio session keeps the app alive in the background, so
        // starting from `didEnterBackground` still executes. (Starting from
        // `willResignActive` would also fire for Control Center and alerts.)
        observers.append(NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.appDidEnterBackground() }
        })
    }

    // MARK: Starting and stopping

    /// Shows the system PiP window (from the "Pop out" button or the background
    /// auto-start). Attaches the frame renderer first; if no frame has arrived
    /// yet the start is retried the moment the first one lands.
    func startSystemPiP() {
        guard canStartSystemPiP else { return }
        attachRenderer()
        ensureController()
        guard let pip = pipController else { return }
        if pip.isPictureInPicturePossible {
            pip.startPictureInPicture()
        } else {
            pendingStart = true
            pendingStartTimeout?.cancel()
            pendingStartTimeout = Task { [weak self] in
                try? await Task.sleep(for: .seconds(5))
                guard let self, !Task.isCancelled else { return }
                self.pendingStart = false
            }
        }
    }

    func stopSystemPiP() {
        pendingStart = false
        pipController?.stopPictureInPicture()
    }

    /// Called from `CallManager.teardownMedia`: a PiP window must never outlive its call.
    func callDidEnd() {
        pendingStart = false
        pendingStartTimeout?.cancel()
        pendingStartTimeout = nil
        stopStallCheck()
        if isSystemPiPActive { pipController?.stopPictureInPicture() }
        detachRenderer()
        displayLayer?.flush()
        displayLayer = nil
        pipController = nil
        controllerLayer = nil
    }

    /// The remote track was replaced mid-call (renegotiation). If system PiP is
    /// running or waiting for its first frame, follow the new track.
    func remoteTrackDidChange(_ track: RTCVideoTrack?) {
        guard isSystemPiPActive || pendingStart else { return }
        guard let track else { return }  // Nil: the stall watchdog drops PiP.
        attachRenderer(to: track)
    }

    // MARK: Wiring

    private func appDidEnterBackground() {
        // Only auto-start when a video call is actually live; the `canStart`
        // gate also requires remote video, so an audio call never pops a window.
        guard canStartSystemPiP else { return }
        // Round 12: Settings › Calls › "Picture in Picture when you leave Modula" (default on).
        guard CallPictureInPicturePreference.isEnabled else { return }
        startSystemPiP()
    }

    private func attachRenderer() {
        guard let track = CallManager.shared.media?.remoteVideoTrack else { return }
        attachRenderer(to: track)
    }

    private func attachRenderer(to track: RTCVideoTrack) {
        if remoteTrack === track, renderer != nil { return }
        detachRenderer()
        ensureDisplayLayer()
        guard let layer = displayLayer else { return }
        let renderer = CallPiPVideoRenderer(displayLayer: layer) { [weak self] in
            Task { @MainActor in self?.retryPendingStart() }
        }
        track.add(renderer)
        self.renderer = renderer
        self.remoteTrack = track
    }

    private func detachRenderer() {
        if let track = remoteTrack, let renderer { track.remove(renderer) }
        renderer = nil
        remoteTrack = nil
    }

    private func ensureDisplayLayer() {
        guard displayLayer == nil else { return }
        let layer = AVSampleBufferDisplayLayer()
        layer.videoGravity = .resizeAspectFill
        displayLayer = layer
    }

    private func ensureController() {
        guard let layer = displayLayer else { return }
        // The content source keeps the layer it was built with; a new layer
        // (new call) needs a new controller.
        guard pipController == nil || controllerLayer !== layer else { return }
        let source = AVPictureInPictureController.ContentSource(
            sampleBufferDisplayLayer: layer, playbackDelegate: self)
        let controller = AVPictureInPictureController(contentSource: source)
        controller.delegate = self
        pipController = controller
        controllerLayer = layer
    }

    private func retryPendingStart() {
        guard pendingStart, let pip = pipController, !isSystemPiPActive else { return }
        if pip.isPictureInPicturePossible {
            pendingStart = false
            pendingStartTimeout?.cancel()
            pendingStartTimeout = nil
            pip.startPictureInPicture()
        }
    }

    // MARK: Stall watchdog

    /// The far end turned their camera off (or the network stalled): no frames
    /// for 3s means PiP would freeze on their last frame, so drop back to the
    /// in-app floating window instead. The user can pop out again when video resumes.
    private func startStallCheck() {
        stopStallCheck()
        stallCheckTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled else { return }
                if let renderer = self.renderer, renderer.secondsSinceLastFrame() > 3 {
                    self.stopSystemPiP()
                    return
                }
            }
        }
    }

    private func stopStallCheck() {
        stallCheckTask?.cancel()
        stallCheckTask = nil
    }
}

// MARK: - AVPictureInPictureControllerDelegate

extension CallPiPController: AVPictureInPictureControllerDelegate {
    nonisolated func pictureInPictureControllerDidStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            isSystemPiPActive = true
            pendingStart = false
            pendingStartTimeout?.cancel()
            pendingStartTimeout = nil
            // The full-screen call hides behind the system window.
            CallManager.shared.isMinimized = true
            startStallCheck()
        }
    }

    nonisolated func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            isSystemPiPActive = false
            stopStallCheck()
            detachRenderer()
            guard CallManager.shared.session != nil else { return }
            // The user closed the window: back to the in-app floating window (tap it
            // to go full-screen). Tapping the window to expand instead goes through
            // `restoreUserInterfaceForPictureInPictureStop`, which clears minimised.
            if !restoringToFullScreen { CallManager.shared.isMinimized = true }
            restoringToFullScreen = false
        }
    }

    nonisolated func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        failedToStartPictureInPictureWithError error: Error
    ) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            isSystemPiPActive = false
            pendingStart = false
            pendingStartTimeout?.cancel()
            pendingStartTimeout = nil
        }
    }

    nonisolated func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        // State hops to the main actor; the completion is called synchronously
        // (it cannot be captured by the Task: it is not Sendable).
        Task { @MainActor [weak self] in
            guard let self else { return }
            // The user tapped the PiP window: return to the full-screen call.
            restoringToFullScreen = true
            CallManager.shared.isMinimized = false
        }
        completionHandler(true)
    }
}

// MARK: - AVPictureInPictureSampleBufferPlaybackDelegate

extension CallPiPController: AVPictureInPictureSampleBufferPlaybackDelegate {
    /// Live video has no pause in the media sense; pausing the window just stops
    /// feeding frames (the last frame stays up) and audio keeps flowing through
    /// CallKit. Resuming feeds frames again.
    nonisolated func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController, setPlaying playing: Bool
    ) {
        paused = !playing
        Task { @MainActor [weak self] in self?.renderer?.setPaused(!playing) }
    }

    nonisolated func pictureInPictureControllerTimeRangeForPlayback(
        _ pictureInPictureController: AVPictureInPictureController
    ) -> CMTimeRange {
        // Live: no seekable range.
        CMTimeRange(start: .zero, duration: .positiveInfinity)
    }

    nonisolated func pictureInPictureControllerIsPlaybackPaused(
        _ pictureInPictureController: AVPictureInPictureController
    ) -> Bool {
        paused
    }

    nonisolated func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        skipByInterval skipInterval: CMTime,
        completion: @escaping () -> Void
    ) {
        completion()  // Live video: nothing to skip.
    }

    /// Live video: the render size follows the incoming frames; there is no
    /// variant to pick, so nothing to adjust when the window resizes.
    nonisolated func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        didTransitionToRenderSize newRenderSize: CMVideoDimensions
    ) {
    }
}

// MARK: - Frame renderer (WebRTC -> sample buffers)

/// Feeds remote WebRTC frames into an `AVSampleBufferDisplayLayer`, which is the
/// video source for system Picture in Picture. WebRTC calls `renderFrame` on its
/// own thread, so all state here is guarded by a lock and the (single) conversion
/// runs on a serial queue; a frame that arrives while a conversion is running is
/// dropped rather than queued, so PiP never lags behind the live call.
// CoreVideo pools are designed for cross-thread use, and this one is only
// ever touched on the renderer's single serial queue. The conformance is
// what lets the pool live in the lock-guarded RendererState and travel
// through the @Sendable withLock closures.
extension CVPixelBufferPool: @unchecked Sendable {}

private final class CallPiPVideoRenderer: NSObject, RTCVideoRenderer, @unchecked Sendable {
    private let displayLayer: AVSampleBufferDisplayLayer
    private let queue = DispatchQueue(label: "digital.modula.callpip.render", qos: .userInitiated)
    private let ciContext = CIContext()
    private let lock = OSAllocatedUnfairLock(initialState: RendererState())
    private let onFirstFrame: () -> Void

    private struct RendererState {
        var busy = false
        var paused = false
        var pool: CVPixelBufferPool?
        var poolSize: CGSize = .zero
        var lastFrameAt: Date?
        var didReportFirstFrame = false
    }

    init(displayLayer: AVSampleBufferDisplayLayer, onFirstFrame: @escaping () -> Void) {
        self.displayLayer = displayLayer
        self.onFirstFrame = onFirstFrame
        super.init()
    }

    func setSize(_ size: CGSize) {
        // The display layer sizes itself from the frames it receives.
    }

    func renderFrame(_ frame: RTCVideoFrame?) {
        guard let frame else { return }
        let shouldProcess = lock.withLock { state in
            guard !state.paused, !state.busy else { return false }
            state.busy = true
            return true
        }
        guard shouldProcess else { return }
        queue.async { [weak self] in
            self?.process(frame)
        }
    }

    func setPaused(_ paused: Bool) {
        lock.withLock { $0.paused = paused }
    }

    func secondsSinceLastFrame() -> TimeInterval {
        lock.withLock { state in
            guard let at = state.lastFrameAt else { return .infinity }
            return Date().timeIntervalSince(at)
        }
    }

    private func process(_ frame: RTCVideoFrame) {
        defer { lock.withLock { $0.busy = false } }
        // Remote frames come from the VideoToolbox decoder as CVPixelBuffers.
        // Anything else cannot be turned into a sample buffer; skipping it is
        // safer than crashing, and the stall watchdog drops PiP if this persists.
        guard let pixelBuffer = (frame.buffer as? RTCCVPixelBuffer)?.pixelBuffer else { return }
        let rotated = frame.rotation == ._90 || frame.rotation == ._270
        let width = CVPixelBufferGetWidth(pixelBuffer)
        let height = CVPixelBufferGetHeight(pixelBuffer)
        let outSize = CGSize(width: rotated ? height : width, height: rotated ? width : height)
        guard outSize.width > 0, outSize.height > 0,
              let outBuffer = makeOutputBuffer(size: outSize) else { return }
        // The frame carries the rotation needed to display it upright (the same
        // rotation `RTCMTLVideoView` applies in-app); CoreImage applies it here.
        let image = CIImage(cvPixelBuffer: pixelBuffer).oriented(orientation(for: frame.rotation))
        ciContext.render(image, to: outBuffer)
        guard let sampleBuffer = makeSampleBuffer(from: outBuffer) else { return }
        guard displayLayer.isReadyForMoreMediaData else { return }
        if displayLayer.status == .failed {
            displayLayer.flush()
            return
        }
        displayLayer.enqueue(sampleBuffer)
        let isFirst = lock.withLock { state -> Bool in
            state.lastFrameAt = Date()
            if state.didReportFirstFrame { return false }
            state.didReportFirstFrame = true
            return true
        }
        if isFirst { onFirstFrame() }
    }

    private func orientation(for rotation: RTCVideoRotation) -> CGImagePropertyOrientation {
        switch rotation {
        case ._0: return .up
        case ._90: return .right
        case ._180: return .down
        case ._270: return .left
        @unknown default: return .up
        }
    }

    private func makeOutputBuffer(size: CGSize) -> CVPixelBuffer? {
        let needsPool = lock.withLock { state in
            state.pool == nil || state.poolSize != size
        }
        if needsPool {
            var pool: CVPixelBufferPool?
            let attributes: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: Int(size.width),
                kCVPixelBufferHeightKey as String: Int(size.height),
                kCVPixelBufferIOSurfacePropertiesKey as String: [:],
            ]
            CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &pool)
            // Copy to a let: the @Sendable withLock closure may not capture the
            // mutable `pool` var (CVPixelBufferPoolCreate needs it as inout).
            let createdPool = pool
            lock.withLock { state in
                state.pool = createdPool
                state.poolSize = size
            }
        }
        guard let pool = lock.withLock({ $0.pool }) else { return nil }
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
        return buffer
    }

    private func makeSampleBuffer(from pixelBuffer: CVPixelBuffer) -> CMSampleBuffer? {
        var formatDescription: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(
            allocator: nil, imageBuffer: pixelBuffer, formatDescriptionOut: &formatDescription
        ) == noErr, let formatDescription else { return nil }
        // Live stream: present each frame as soon as it is converted.
        var timing = CMSampleTimingInfo(
            duration: CMTime(value: 1, timescale: 30),
            presentationTimeStamp: CMTime(seconds: CACurrentMediaTime(), preferredTimescale: 1000),
            decodeTimeStamp: .invalid
        )
        var sampleBuffer: CMSampleBuffer?
        guard CMSampleBufferCreateForImageBuffer(
            allocator: nil, imageBuffer: pixelBuffer, dataReady: true,
            makeDataReadyCallback: nil, refcon: nil, formatDescription: formatDescription,
            sampleTiming: &timing, sampleBufferOut: &sampleBuffer
        ) == noErr else { return nil }
        return sampleBuffer
    }
}
