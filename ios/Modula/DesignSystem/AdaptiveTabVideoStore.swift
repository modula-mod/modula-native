import AVFoundation
import Observation
import SwiftUI

// MARK: - Adaptive tab: video hand-off
//
// The mini video in the adaptive tab plays the SAME
// ModulaVideoPlaybackController (and so the same AVPlayer) the feed or
// post surface was playing. Nothing is re-attached, so picture, position
// and sound carry on without a restart. The surface lends its controller;
// while the strip holds it, every release the surface would normally do
// (scrolled away, no longer the active video, left the post) is refused,
// and a surface that comes back for the same attachment adopts the held
// controller instead of making a new one.

/// Which post a video surface belongs to, set by the post renderer.
struct AdaptiveVideoPostContext: Equatable, Sendable {
    var postID: String
    var body: String?
    var authorName: String?
    var authorHandle: String?

    /// No title exists in the data: the post's own text, else the author.
    var title: String {
        let text = (body ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { return text }
        if let authorName, !authorName.isEmpty { return authorName }
        if let authorHandle, !authorHandle.isEmpty { return "@\(authorHandle)" }
        return ""
    }

    var authorLine: String? {
        guard let authorHandle, !authorHandle.isEmpty else { return authorName }
        return "@\(authorHandle)"
    }
}

extension EnvironmentValues {
    @Entry var adaptiveVideoPost: AdaptiveVideoPostContext? = nil
}

@MainActor @Observable
final class AdaptiveTabVideoStore {
    static let shared = AdaptiveTabVideoStore()

    struct Session {
        let attachmentID: AttachmentID
        let controller: ModulaVideoPlaybackController
        let post: AdaptiveVideoPostContext?
        let aspect: CGFloat
    }

    /// The video the strip is holding. Nil when nothing is handed over.
    private(set) var session: Session?
    /// Surfaces currently mounted, per attachment, so closing the strip
    /// while its post is on screen gives the video back instead of
    /// tearing down a player the post is still showing.
    @ObservationIgnored private var mounted: [AttachmentID: Int] = [:]

    private init() {}

    func isHolding(_ controller: ModulaVideoPlaybackController) -> Bool {
        session?.controller === controller
    }

    func heldController(for id: AttachmentID) -> ModulaVideoPlaybackController? {
        guard let session, session.attachmentID == id else { return nil }
        return session.controller
    }

    func surfaceMounted(_ id: AttachmentID) {
        mounted[id, default: 0] += 1
    }

    func surfaceUnmounted(_ id: AttachmentID) {
        if let n = mounted[id] { mounted[id] = n > 1 ? n - 1 : nil }
    }

    /// A video the person started or unmuted has left the screen (scrolled
    /// off, no longer active, or its post closed). Only then does it move
    /// into the strip; muted autoplay never does.
    @discardableResult
    func handOffIfEligible(controller: ModulaVideoPlaybackController,
                           attachmentID: AttachmentID,
                           post: AdaptiveVideoPostContext?,
                           aspect: CGFloat) -> Bool {
        guard controller.adaptiveEngaged, controller.player != nil else { return false }
        if let session {
            if session.controller === controller { return true }
            // Another video already lives in the strip: leave it be.
            return false
        }
        session = Session(attachmentID: attachmentID, controller: controller, post: post, aspect: aspect)
        ModulaSignpost.event("AdaptiveVideoHandOff")
        return true
    }

    /// The source video is back on screen: it shows the held player itself,
    /// so the strip steps aside. The controller stays the surface's.
    func sourceReturned(_ id: AttachmentID) {
        guard let session, session.attachmentID == id else { return }
        self.session = nil
        ModulaSignpost.event("AdaptiveVideoReturned")
    }

    /// The strip's close button: stop and dismiss. If the post is still
    /// mounted somewhere the surface keeps its controller; otherwise the
    /// player goes back to the pool.
    func close() {
        guard let session else { return }
        self.session = nil
        session.controller.adaptiveEngaged = false
        session.controller.pause()
        if (mounted[session.attachmentID] ?? 0) == 0 {
            session.controller.release()
        }
    }

    /// Called once a real release has happened.
    func forget(_ controller: ModulaVideoPlaybackController) {
        controller.adaptiveEngaged = false
    }
}

/// A bare AVPlayerLayer for the strip's thumbnail, showing the held player.
struct AdaptiveTabPlayerLayer: UIViewRepresentable {
    let player: AVPlayer

    final class LayerView: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    func makeUIView(context: Context) -> LayerView {
        let view = LayerView()
        view.playerLayer.videoGravity = .resizeAspectFill
        view.playerLayer.player = player
        view.isUserInteractionEnabled = false
        return view
    }

    func updateUIView(_ view: LayerView, context: Context) {
        if view.playerLayer.player !== player { view.playerLayer.player = player }
    }

    static func dismantleUIView(_ view: LayerView, coordinator: ()) {
        // Detach only this layer; the player itself keeps playing elsewhere.
        view.playerLayer.player = nil
    }
}
