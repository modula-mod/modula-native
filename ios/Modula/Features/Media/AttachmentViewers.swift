import AVKit
import Observation
import PDFKit
import SwiftUI
import WebKit

enum AttachmentViewerRoute: Equatable, Sendable {
    case image
    case video
    case pdf
    case document
    case audio
    case unsupported

    static func resolve(_ attachment: ModulaAttachment) -> Self {
        guard attachment.isAvailable else { return .unsupported }
        switch attachment.kind {
        case .image: return AttachmentViewerRoute.image
        case .video: return AttachmentViewerRoute.video
        case .pdf: return AttachmentViewerRoute.pdf
        case .document: return AttachmentViewerRoute.document
        case .audio: return AttachmentViewerRoute.audio
        case .unknown: return AttachmentViewerRoute.unsupported
        }
    }
}

struct AttachmentViewerRouter: View {
    let attachment: ModulaAttachment
    var imageGallery: [ModulaAttachment] = []
    /// Round 11: shown under each photo in the viewer (usually the post's text). A photo's own
    /// alt text wins when it has one.
    var caption: String? = nil
    /// Blocked unless the caller establishes the audience: a post
    /// attachment carries its post, the person's own mail is established.
    var shareGate: ShareGate = .blocked
    var onDismiss: () -> Void

    var body: some View {
        switch AttachmentViewerRoute.resolve(attachment) {
        case .image:
            // Round 11: videos in a post gallery are pages too (they play in place), so swiping
            // through a mixed carousel no longer skips them.
            let pages = imageGallery.filter { ($0.kind == .image || $0.kind == .video) && $0.isAvailable }
            let gallery = pages.contains(where: { $0.id == attachment.id }) ? pages : [attachment]
            ModulaMediaViewer(
                items: gallery.map { Self.viewerItem($0, caption: caption, shareGate: shareGate) },
                initialID: attachment.id,
                onDismiss: onDismiss
            )
        case .video:
            ModulaVideoViewer(attachment: attachment, shareGate: shareGate, onDismiss: onDismiss)
        case .pdf:
            ModulaPDFViewer(attachment: attachment, shareGate: shareGate, onDismiss: onDismiss)
        case .document:
            ModulaDocumentPreview(attachment: attachment, shareGate: shareGate, onDismiss: onDismiss)
        case .audio:
            ModulaAudioViewer(attachment: attachment, shareGate: shareGate, onDismiss: onDismiss)
                .modulaPullDownToDismiss(onDismiss)
        case .unsupported:
            NavigationStack {
                ContentUnavailableView(
                    "Attachment unavailable",
                    systemImage: ModulaSystemSymbol.validated("doc.questionmark", fallback: "doc"),
                    description: Text("This attachment has no supported local or remote content.")
                )
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Done", action: onDismiss) }
                }
            }
        }
    }
}

extension AttachmentViewerRouter {
    static func viewerItem(_ attachment: ModulaAttachment, caption: String?, shareGate: ShareGate = .blocked) -> ModulaMediaViewerItem {
        let alt = attachment.accessibilityDescription?.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = (alt?.isEmpty == false) ? alt : caption
        let source: ModulaMediaViewerSource?
        if attachment.kind == .video, let url = attachment.playableURL {
            source = .video(url, poster: attachment.bestPreviewURL)
        } else {
            source = (attachment.playableURL ?? attachment.bestPreviewURL).map(ModulaMediaViewerSource.remote)
        }
        return ModulaMediaViewerItem(
            id: attachment.id,
            // A video is never titled by its filename, in a mixed gallery
            // any more than in the full-screen player.
            title: attachment.kind == .video ? "Video" : attachment.displayName,
            source: source,
            accessibilityDescription: attachment.accessibilityLabel,
            caption: text,
            shareGate: shareGate
        )
    }
}

// MARK: - Full-screen video player (2026-12-15)
//
// One custom player over the shared engine (`ModulaVideoPlaybackController`):
// the native AVPlayerLayer untouched, SwiftUI Liquid Glass chrome through the
// kit, no navigation bar and never a filename. The screenshot this replaces
// had a Done pill, "Camera.mov" centred in black, an edge-to-edge grey slab
// with times clipped by the screen edges and seven crowded controls on a
// three-second clip. Nothing here is drawn that does not work for this asset
// on this device: captions only with a proven legible track, quality only on
// a real HLS stream, skip only on clips long enough to skip in, no volume or
// brightness swipe, no lock, no seamless-loop or live-ambilight claim.

/// Pure player arithmetic, no AVFoundation types, so the tests can pin it.
enum ModulaVideoPlayerLogic {
    /// Speeds the full-screen player offers. The engine applies a validated
    /// rate and re-applies it after resume, seek and loop.
    static let rates: [Float] = [0.5, 0.75, 1, 1.25, 1.5, 2]
    /// At or below this, skip buttons would only clamp to the ends.
    static let skipThreshold: TimeInterval = 15
    static let autoHideSeconds: Double = 3

    nonisolated static func clock(_ seconds: Double) -> String {
        guard seconds.isFinite else { return "0:00" }
        let total = max(0, Int(seconds.rounded()))
        if total >= 3600 {
            return String(format: "%d:%02d:%02d", total / 3600, (total % 3600) / 60, total % 60)
        }
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    /// The elapsed label beside a total, never a remaining time. The
    /// 2026-12-16 phone screenshot read "0:03" on the left and "0:00" on
    /// the right of a finished three-second clip, because the right-hand
    /// label was remaining time with negative-zero suppressed — correct
    /// arithmetic that read as a broken player. The right-hand label is
    /// now always the total, elapsed floors instead of rounding up into
    /// a second that has not played, and the last fraction snaps to the
    /// total so a finished clip reads "0:03 / 0:03", not "0:02 / 0:04".
    nonisolated static func elapsedClock(elapsed: Double, duration: Double) -> String {
        guard duration.isFinite, duration > 0 else { return clock(elapsed) }
        let clamped = min(max(elapsed.isFinite ? elapsed : 0, 0), duration)
        if duration - clamped <= endTolerance { return clock(duration) }
        return clock(clamped.rounded(.down))
    }

    /// How close to the end counts as the end. The shared engine ticks
    /// every 0.25 s, so the last published progress of a finished clip
    /// can sit a tick short of 1; a person who pauses inside this
    /// fraction of the end is offered Replay rather than a Play that
    /// would finish instantly.
    static let endTolerance: TimeInterval = 0.35

    nonisolated static func showsSkip(duration: TimeInterval) -> Bool {
        duration.isFinite && duration > skipThreshold
    }

    /// A known, finite length is what earns a scrubber. Unknown or indefinite
    /// duration gets no scrubber, no times and no skip — never a movable 0:00.
    nonisolated static func hasTimeline(duration: TimeInterval) -> Bool {
        duration.isFinite && duration > 0
    }

    nonisolated static func isEnded(progress: Double, duration: TimeInterval, wantsPlayback: Bool) -> Bool {
        guard hasTimeline(duration: duration), !wantsPlayback, progress.isFinite else { return false }
        let clamped = min(max(progress, 0), 1)
        return clamped >= 0.999 || duration * (1 - clamped) <= endTolerance
    }

    /// What the one primary button (centre and panel alike) does right
    /// now, decided once so the two can never disagree about the glyph,
    /// the label or the action.
    enum PrimaryAction: Equatable, Sendable { case play, pause, replay }

    nonisolated static func primaryAction(progress: Double, duration: TimeInterval,
                                          wantsPlayback: Bool) -> PrimaryAction {
        if isEnded(progress: progress, duration: duration, wantsPlayback: wantsPlayback) {
            return .replay
        }
        return wantsPlayback ? .pause : .play
    }

    /// The scrubber track's own height, pinned because the first version
    /// lost it: the capsules carried no height of their own inside a
    /// ZStack whose tallest child was the 12 pt thumb, so the track drew
    /// 12 pt thick (18 while dragging) whatever the 4 pt frame said.
    nonisolated static func timelineTrackHeight(scrubbing: Bool) -> CGFloat {
        scrubbing ? 7 : 4
    }

    /// The panel's control row wraps instead of squeezing 44 pt targets:
    /// at accessibility sizes always, and on a narrow phone when the
    /// controls that really exist for this asset do not fit the panel.
    nonisolated static func controlRowWraps(panelWidth: CGFloat, controlCount: Int,
                                            accessibilitySize: Bool) -> Bool {
        guard controlCount > 0 else { return false }
        if accessibilitySize { return true }
        let needed = CGFloat(controlCount) * 44 + CGFloat(controlCount - 1) * 4 + 8
        return needed > panelWidth - 28
    }

    /// Chrome hides only while frames are actually moving and nothing needs
    /// it: never paused, scrubbing, with a panel open, buffering, in error,
    /// or while VoiceOver or Switch Control is running.
    nonisolated static func canAutoHide(state: MediaPlaybackState, scrubbing: Bool, panelOpen: Bool,
                                        voiceOver: Bool, switchControl: Bool) -> Bool {
        state == .playing && !scrubbing && !panelOpen && !voiceOver && !switchControl
    }

    /// The aspect-fit size of the video inside the bounds; full bounds when
    /// the video size is not known yet. Never a stretch.
    nonisolated static func fitSize(video: CGSize?, in bounds: CGSize) -> CGSize {
        guard let video, video.width > 0, video.height > 0, bounds.width > 0, bounds.height > 0 else {
            return bounds
        }
        let scale = min(bounds.width / video.width, bounds.height / video.height)
        return CGSize(width: video.width * scale, height: video.height * scale)
    }

    /// Fit/Fill exists only when the video aspect really differs from the
    /// screen's (about 2%); otherwise there is nothing to toggle.
    nonisolated static func showsFitFill(video: CGSize?, in bounds: CGSize) -> Bool {
        guard let video, video.width > 0, video.height > 0, bounds.width > 0, bounds.height > 0 else {
            return false
        }
        let videoAspect = video.width / video.height
        let boundsAspect = bounds.width / bounds.height
        return abs(videoAspect - boundsAspect) / boundsAspect > 0.02
    }

    /// All loaded ranges as clamped fractions, gaps kept: hiding a gap in
    /// the buffer bar would be a lie about what can play.
    nonisolated static func normalizedRanges(_ ranges: [(start: Double, duration: Double)],
                                             duration: Double) -> [ClosedRange<Double>] {
        guard duration.isFinite, duration > 0 else { return [] }
        return ranges.compactMap { range in
            guard range.start.isFinite, range.duration.isFinite, range.duration > 0 else { return nil }
            let lower = min(max(range.start / duration, 0), 1)
            let upper = min(max((range.start + range.duration) / duration, 0), 1)
            return upper > lower ? lower...upper : nil
        }.sorted { $0.lowerBound < $1.lowerBound }
    }

    /// The floating transport: 16 pt insets on a phone, centred and capped
    /// in landscape or on iPad, never stretched edge to edge.
    nonisolated static func panelWidth(available: CGFloat) -> CGFloat {
        min(640, max(0, available - 32))
    }

    /// VoiceOver adjustable step: 10 seconds, or a tenth of a short clip.
    nonisolated static func adjustableStep(duration: TimeInterval) -> Double {
        guard hasTimeline(duration: duration) else { return 0 }
        return duration > 100 ? 10 : max(1, duration / 10)
    }

    nonisolated static func validatedRate(_ value: Float) -> Float {
        rates.contains(value) ? value : 1
    }

    nonisolated static func rateLabel(_ rate: Float) -> String {
        String(format: "%g×", Double(rate))
    }
}

struct ModulaVideoViewer: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.accessibilitySwitchControlEnabled) private var switchControl
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.modulaContrastTransparency) private var inAppContrastTransparency
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase
    let attachment: ModulaAttachment
    var shareGate: ShareGate = .blocked
    var onDismiss: () -> Void
    @State private var controller = ModulaVideoPlaybackController()
    @State private var download = AttachmentDownloadModel()
    @State private var chromeVisible = true
    @State private var interactions = 0
    @State private var scrubbing = false
    @State private var panel: Panel?
    @State private var fillsScreen = false
    @State private var showsSpinner = false
    @State private var captionsOn = false
    @State private var shareItem: ShareSheetItem?
    @AppStorage("video.viewer.loop") private var loops = false
    @AppStorage("video.viewer.rate") private var savedRate = 1.0
    @Environment(AppEnvironment.self) private var app

    private enum Panel: Equatable { case speed, more }

    /// Speed (#3): stream the remote URL directly — the viewer used to wait for
    /// the whole file to download before the first frame. A cached file still
    /// wins when present, so offline playback is unchanged.
    private var playableURL: URL? {
        if case .downloaded(let url) = download.state { return url }
        return attachment.playableURL
    }

    private var glassAccessibility: ModulaGlassAccessibility {
        ModulaGlassAccessibility.resolve(systemReduceTransparency: reduceTransparency,
                                         systemContrast: contrast,
                                         inApp: inAppContrastTransparency)
    }

    /// The video's own size: AVFoundation's once known, else the payload's.
    private var videoSize: CGSize? { controller.naturalSize ?? attachment.dimensions }

    private var canAutoHide: Bool {
        ModulaVideoPlayerLogic.canAutoHide(state: controller.state, scrubbing: scrubbing,
                                           panelOpen: panel != nil, voiceOver: voiceOver,
                                           switchControl: switchControl)
    }

    private struct HideToken: Equatable {
        var interactions: Int
        var eligible: Bool
        var visible: Bool
    }

    var body: some View {
        // Only the picture ignores the safe area, never the chrome. The
        // first version put ignoresSafeArea() outside the one
        // GeometryReader, which zeroes the insets that reader reports —
        // so the chrome padded itself by insets.top + 8 with insets.top
        // always 0, and Andrei's phone showed the close button on the
        // clock and the AirPlay/PiP circles on the signal and battery
        // (2026-12-16). Now black and the picture are full-bleed, the
        // chrome is laid out inside the real safe area, and the status
        // bar and home indicator follow the chrome: there while the
        // controls are, gone with them, never underneath them.
        ZStack {
            Color.black.ignoresSafeArea()
            if let url = playableURL {
                AnyView(stage(url: url))
            } else {
                // No local file and no remote URL: nothing to play.
                VStack(spacing: 16) {
                    ContentUnavailableView("Video unavailable", systemImage: "video.badge.exclamationmark",
                                           description: Text("This video has no playable file."))
                    closeButton
                }
                .foregroundStyle(.white)
            }
        }
        // A dark player in every app theme, so the glass kit, its
        // material and opaque fallbacks, and the status bar all resolve
        // against the black they actually sit on.
        .environment(\.colorScheme, .dark)
        .statusBarHidden(!chromeVisible)
        .persistentSystemOverlays(chromeVisible ? .automatic : .hidden)
        .modulaPullDownToDismiss(onDismiss)
        .modulaShareSheet(item: $shareItem)
        .task(id: attachment.id) {
            // Speed (#3): playback streams, so never start a full download here —
            // only pick up a file that is already on disk.
            download.prepare(attachment, downloadsRemote: false, shareGate: shareGate, manager: app.attachmentDownloads)
        }
        .task(id: HideToken(interactions: interactions, eligible: canAutoHide, visible: chromeVisible)) {
            // Auto-hide only while playing; every interaction restarts this.
            guard chromeVisible, canAutoHide else { return }
            try? await Task.sleep(for: .seconds(ModulaVideoPlayerLogic.autoHideSeconds))
            guard !Task.isCancelled, canAutoHide else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { chromeVisible = false }
        }
        .task(id: controller.state) {
            // A spinner only after about 300 ms of preparing or buffering, so
            // a fast start never flickers one.
            showsSpinner = false
            guard controller.state == .preparing || controller.state == .stalled else { return }
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            showsSpinner = controller.state == .preparing || controller.state == .stalled
        }
        .onChange(of: controller.state) { _, state in
            // Pause, error and buffering always bring the chrome back.
            if state != .playing { showChrome() }
        }
        .onChange(of: scenePhase) { _, phase in
            // Background: PiP is left alone; anything else pauses and comes
            // back paused with chrome — no surprise auto-resume with sound.
            if phase == .background, !ModulaPiP.shared.isActive(controller.player) {
                controller.pause()
                showChrome()
            }
        }
        .onDisappear { download.cancel(attachment.id) }
    }

    private func showChrome() {
        interactions += 1
        if !chromeVisible {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { chromeVisible = true }
        }
    }

    private func interacted() {
        interactions += 1
        chromeVisible = true
    }

    // MARK: Stage

    /// The full-bleed picture: backdrop, poster, the untouched native
    /// layer and the tap surface. No chrome in here, so nothing in this
    /// view has to know where the status bar is.
    @ViewBuilder
    private func picture(in bounds: CGSize) -> some View {
        let fit = ModulaVideoPlayerLogic.fitSize(video: videoSize, in: bounds)
        let rect = fillsScreen ? bounds : fit
        ZStack {
            backdrop(in: bounds)
            // The poster, at the picture's own size, until the layer's first
            // frame fades in over it (the layer holds itself at opacity 0
            // until ready for display). Never a spinner over black when a
            // poster exists.
            if let poster = attachment.bestPreviewURL {
                posterImage(poster, blurred: false)
                    .frame(width: rect.width, height: rect.height)
                    .clipped()
                    .accessibilityHidden(true)
            }
            if let player = controller.player {
                // Pooled AVPlayerLayer, native path untouched: no filter,
                // shader or colour override. Fit is the computed rect, Fill
                // crops with resizeAspectFill; never a stretch.
                ModulaPlayerLayerView(player: player,
                                      gravity: fillsScreen ? .resizeAspectFill : .resizeAspect,
                                      autoPiP: !controller.isMuted && controller.wantsPlayback)
                    .frame(width: rect.width, height: rect.height)
                    .accessibilityHidden(true)
            }
            tapLayer(in: bounds)
            if controller.player?.isExternalPlaybackActive == true {
                Label("Playing on AirPlay", systemImage: "airplay.video")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background {
                        Color.clear.modulaGlass(in: Capsule(), interactive: false, neverClear: true)
                    }
                    .allowsHitTesting(false)
            }
            // With the chrome up the spinner takes the centre transport's
            // place instead of spinning underneath it; tapped away, it
            // still shows here, so buffering is never invisible.
            if showsSpinner, !chromeVisible, controller.state != .failed {
                spinner
            }
        }
        .frame(width: bounds.width, height: bounds.height)
    }

    private var spinner: some View {
        ProgressView()
            .controlSize(.large)
            .tint(.white)
            .frame(width: 64, height: 64)
            .background {
                Color.clear.modulaGlass(in: Circle(), interactive: false)
            }
            .allowsHitTesting(false)
            .accessibilityLabel(controller.state == .stalled ? "Buffering" : "Loading video")
    }

    @ViewBuilder
    private func stage(url: URL) -> some View {
        ZStack {
            // The picture alone ignores the safe area; the failure card
            // and the chrome keep the real one (see body).
            GeometryReader { proxy in
                picture(in: proxy.size)
            }
            .ignoresSafeArea()
            if controller.state == .failed {
                AnyView(failureCard)
            } else if chromeVisible {
                AnyView(chrome)
            }
        }
        .onAppear {
            captionsOn = ModulaVideoCaptions.effective
            controller.autoplayAllowed = false
            controller.resumesPosition = true
            controller.endBehavior = loops ? .loop : .pause
            controller.attach(url: url, durationHint: attachment.duration)
            // The viewer remembers the last speed you picked, validated: a
            // stored value outside the offered list is never applied.
            let rate = ModulaVideoPlayerLogic.validatedRate(Float(savedRate))
            if rate != 1 { controller.setRate(rate) }
            controller.play()
        }
        .onChange(of: url) { _, newURL in
            // A cached file turned up after the stream started: prefer it,
            // at the same position and with the same intent — a paused video
            // never starts playing because its URL was replaced.
            let seconds = controller.currentSeconds
            let wanted = controller.wantsPlayback
            controller.attach(url: newURL, durationHint: attachment.duration)
            if wanted {
                controller.start(at: seconds)
            } else {
                controller.seek(seconds: seconds)
            }
        }
        .onChange(of: controller.rate) { _, rate in savedRate = Double(rate) }
        .onChange(of: loops) { _, enabled in controller.endBehavior = enabled ? .loop : .pause }
        // Hardware keyboard: space play/pause, arrows 10 s, M mute.
        .focusable()
        .focusEffectDisabled()
        .onKeyPress(.space) { performPrimary(); showChrome(); return .handled }
        .onKeyPress(.leftArrow) { controller.skip(by: -10); return .handled }
        .onKeyPress(.rightArrow) { controller.skip(by: 10); return .handled }
        .onKeyPress(characters: CharacterSet(charactersIn: "mM"), phases: .down) { _ in controller.toggleMute(); return .handled }
        .onKeyPress(characters: CharacterSet(charactersIn: "lL"), phases: .down) { _ in loops.toggle(); return .handled }
        .onKeyPress(characters: CharacterSet(charactersIn: "sS"), phases: .down) { _ in _ = controller.cycleRate(); return .handled }
        .onKeyPress(characters: CharacterSet(charactersIn: "jJ"), phases: .down) { _ in controller.skip(by: -5); return .handled }
        .onKeyPress(characters: CharacterSet(charactersIn: "kK"), phases: .down) { _ in controller.skip(by: 5); return .handled }
        .onDisappear { controller.release() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(attachment.accessibilityDescription ?? "Video")
    }

    /// Behind a Fit letterbox: this video's own poster, heavily blurred and
    /// darkened — static, never live ambilight. Plain black with no poster,
    /// under Reduce Transparency or increased contrast, and in Fill.
    @ViewBuilder
    private func backdrop(in bounds: CGSize) -> some View {
        if !fillsScreen, !glassAccessibility.opaque, !glassAccessibility.increasedContrast,
           let poster = attachment.bestPreviewURL {
            posterImage(poster, blurred: true)
                .frame(width: bounds.width, height: bounds.height)
                .clipped()
                .accessibilityHidden(true)
        }
    }

    private func posterImage(_ poster: URL, blurred: Bool) -> some View {
        ModulaRemoteImage(url: poster, cacheKey: "message-inline:\(poster.absoluteString)", maximumPixelSize: 600) { phase in
            if case .success(let image) = phase {
                if blurred {
                    AnyView(Image(uiImage: image).resizable().scaledToFill()
                        .blur(radius: 48).brightness(-0.35).saturation(0.8))
                } else {
                    AnyView(Image(uiImage: image).resizable().scaledToFill())
                }
            } else {
                AnyView(Color.clear)
            }
        }
    }

    /// Single tap toggles chrome. Double tap (long clips only, so short clips
    /// carry no single-tap delay): left/right third skips 10 seconds, centre
    /// plays or pauses. Chrome is drawn above this and never falls through.
    @ViewBuilder
    private func tapLayer(in bounds: CGSize) -> some View {
        let base = Color.clear.contentShape(Rectangle())
        if ModulaVideoPlayerLogic.showsSkip(duration: controller.duration) {
            base
                .onTapGesture(count: 2) { location in
                    let third = bounds.width / 3
                    if location.x < third { controller.skip(by: -10) }
                    else if location.x > third * 2 { controller.skip(by: 10) }
                    else { controller.toggle() }
                    HapticEngine.shared.play(.selection)
                    showChrome()
                }
                .onTapGesture { toggleChrome() }
                .accessibilityHidden(true)
        } else {
            base.onTapGesture { toggleChrome() }
                .accessibilityHidden(true)
        }
    }

    private func toggleChrome() {
        if panel != nil { panel = nil; interacted(); return }
        interactions += 1
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) { chromeVisible.toggle() }
    }

    private var failureCard: some View {
        VStack(spacing: 12) {
            Image(systemName: "video.badge.exclamationmark").font(.title)
            Text("This video couldn't be played").font(.headline)
            if let failure = controller.failure {
                Text(failure.userMessage).font(.subheadline).foregroundStyle(.white.opacity(0.75))
                    .multilineTextAlignment(.center)
            }
            HStack(spacing: 12) {
                Button("Close") { onDismiss() }
                    .frame(minWidth: 44, minHeight: 44)
                Button("Retry", systemImage: "arrow.clockwise") { controller.retry() }
                    .frame(minWidth: 44, minHeight: 44)
            }
            .font(.body.weight(.semibold))
        }
        .foregroundStyle(.white)
        .padding(20)
        .frame(maxWidth: 340)
        .background {
            Color.clear.modulaGlass(in: RoundedRectangle(cornerRadius: 28, style: .continuous),
                                    interactive: false, neverClear: true)
        }
        .padding(.horizontal, 16)
    }

    // MARK: Chrome

    /// Laid out inside the real safe area (see body): the status bar and
    /// home indicator are on screen exactly while this is, and nothing
    /// here can sit under either of them or the Dynamic Island. Three
    /// grouped pieces of glass, not scattered circles and a slab — close
    /// and one AirPlay/PiP capsule at the top, the transport in the
    /// middle, one floating panel at the bottom.
    private var chrome: some View {
        ZStack {
            // A soft legibility dimming behind the glass, only while the
            // chrome is up and never between glass and text. Lighter than
            // the first version's, which over a dark clip turned the
            // panel into a black slab, and dropped entirely under
            // increased contrast or Reduce Transparency, where the kit
            // already gives every surface a real border or an opaque fill.
            if !glassAccessibility.opaque, !glassAccessibility.increasedContrast {
                VStack(spacing: 0) {
                    LinearGradient(colors: [.black.opacity(0.32), .clear], startPoint: .top, endPoint: .bottom)
                        .frame(height: 150)
                    Spacer()
                    LinearGradient(colors: [.clear, .black.opacity(0.32)], startPoint: .top, endPoint: .bottom)
                        .frame(height: 180)
                }
                .ignoresSafeArea()
                .allowsHitTesting(false)
            }
            GeometryReader { proxy in
                VStack(spacing: 0) {
                    topBar
                    Spacer()
                    if showsSpinner {
                        spinner
                    } else {
                        centreTransport
                    }
                    Spacer()
                    if let panel {
                        AnyView(panelView(panel, available: proxy.size.width))
                            .padding(.bottom, 10)
                    }
                    transport(available: proxy.size.width, bounds: proxy.size)
                }
                .padding(.horizontal, 16)
                .padding(.top, 6)
                .padding(.bottom, 6)
                .frame(width: proxy.size.width, height: proxy.size.height)
            }
        }
        .transition(.opacity)
    }

    // Glass is always the background and the glyph always above it, at an
    // explicit size. The first version applied the glass to the button
    // itself and animated the centre glyph with a symbol-effect content
    // transition; on Andrei's phone that centre circle held a tiny,
    // off-centre speck instead of a play, pause or replay glyph
    // (2026-12-16). Nothing a person has to read is inside a glass
    // capture or a symbol transition any more, and no glyph size is left
    // to a text style.
    private var closeButton: some View {
        Button { onDismiss() } label: {
            Image(systemName: "xmark")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .background {
            Color.clear.modulaGlass(in: Circle(), interactive: false)
        }
        .accessibilityLabel("Close video")
    }

    private var topBar: some View {
        HStack(spacing: 10) {
            closeButton
            Spacer()
            // AirPlay and Picture in Picture share one capsule. AirPlay is
            // UIKit: content above the glass, never captured by it, and
            // never inside a glass container.
            HStack(spacing: 2) {
                ModulaAirPlayButton()
                    .frame(width: 44, height: 44)
                    .accessibilityLabel("AirPlay")
                if ModulaPiP.isSupported {
                    Button {
                        interacted()
                        ModulaPiP.shared.start(controller.player)
                    } label: {
                        Image(systemName: "pip.enter")
                            .font(.system(size: 18, weight: .medium))
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Picture in Picture")
                }
            }
            .padding(.horizontal, 4)
            .background {
                Color.clear.modulaGlass(in: Capsule(), interactive: false)
            }
        }
    }

    private var primaryAction: ModulaVideoPlayerLogic.PrimaryAction {
        ModulaVideoPlayerLogic.primaryAction(progress: controller.progress,
                                             duration: controller.duration,
                                             wantsPlayback: controller.wantsPlayback)
    }

    private func performPrimary() {
        interacted()
        switch primaryAction {
        case .replay: controller.replay()
        case .play, .pause: controller.toggle()
        }
    }

    private var primarySymbol: String {
        switch primaryAction {
        case .play: "play.fill"
        case .pause: "pause.fill"
        case .replay: "arrow.counterclockwise"
        }
    }

    private var primaryLabel: String {
        switch primaryAction {
        case .play: "Play"
        case .pause: "Pause"
        case .replay: "Replay"
        }
    }

    /// One primary button, always, whatever the length: a three-second
    /// clip gets a clear play, pause and replay, and only the skip pair
    /// is earned by duration (over 15 s, where 10 s is a skip and not a
    /// clamp to an end). One glass group, container spacing below the
    /// layout spacing.
    private var centreTransport: some View {
        ModulaGlassGroup(spacing: 12) {
            HStack(spacing: 20) {
                if ModulaVideoPlayerLogic.showsSkip(duration: controller.duration) {
                    skipButton("gobackward.10", label: "Back 10 seconds", seconds: -10)
                }
                Button {
                    performPrimary()
                } label: {
                    Image(systemName: primarySymbol)
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(.white)
                        // A play triangle's mass sits left of its box.
                        .offset(x: primaryAction == .play ? 2 : 0)
                        .frame(width: 64, height: 64)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .background {
                    Color.clear.modulaGlass(in: Circle(), interactive: false)
                }
                .accessibilityLabel(primaryLabel)
                if ModulaVideoPlayerLogic.showsSkip(duration: controller.duration) {
                    skipButton("goforward.10", label: "Forward 10 seconds", seconds: 10)
                }
            }
        }
    }

    private func skipButton(_ symbol: String, label: String, seconds: Double) -> some View {
        Button {
            interacted()
            controller.skip(by: seconds)
            HapticEngine.shared.play(.selection)
        } label: {
            // The 10 is part of the symbol, so it is sized to be read.
            Image(systemName: symbol)
                .font(.system(size: 26, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 54, height: 54)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .background {
            Color.clear.modulaGlass(in: Circle(), interactive: false)
        }
        .accessibilityLabel(label)
    }

    // MARK: Bottom transport

    /// One compact floating panel: the timeline, then the primary button
    /// and the secondary controls grouped together. 16 pt insets on a
    /// phone, centred and capped at 640 pt in landscape or on iPad, and
    /// no fixed height, so larger text grows it instead of clipping.
    private func transport(available: CGFloat, bounds: CGSize) -> some View {
        let width = ModulaVideoPlayerLogic.panelWidth(available: available)
        return VStack(spacing: 0) {
            if ModulaVideoPlayerLogic.hasTimeline(duration: controller.duration) {
                ModulaVideoTimeline(controller: controller, scrubbing: $scrubbing) { interacted() }
            }
            controlRow(bounds: bounds, panelWidth: width)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .padding(.vertical, 6)
        .frame(width: width)
        .background {
            // Glass as background, content above; regular glass because the
            // panel carries times that must stay readable over bright video.
            Color.clear.modulaGlass(in: RoundedRectangle(cornerRadius: 26, style: .continuous),
                                    interactive: false, neverClear: true)
        }
        .frame(maxWidth: .infinity)
    }

    /// Play, pause or replay on the left — the same primary action as the
    /// centre, so the panel is never a row of secondary controls with no
    /// way to play in it — and everything else as one tight group on the
    /// right. The first version spread five small glyphs evenly across
    /// the whole panel, which is most of why it read as a sparse slab.
    /// The row wraps instead of shrinking 44 pt targets, at accessibility
    /// sizes and on a phone too narrow for the controls this asset has.
    @ViewBuilder
    private func controlRow(bounds: CGSize, panelWidth: CGFloat) -> some View {
        let buttons = transportButtons(bounds: bounds)
        if ModulaVideoPlayerLogic.controlRowWraps(panelWidth: panelWidth,
                                                  controlCount: buttons.count,
                                                  accessibilitySize: dynamicTypeSize.isAccessibilitySize) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 52), spacing: 4)], spacing: 4) {
                ForEach(Array(buttons.enumerated()), id: \.offset) { _, button in button }
            }
        } else {
            HStack(spacing: 4) {
                if let primary = buttons.first { primary }
                Spacer(minLength: 8)
                ForEach(Array(buttons.dropFirst().enumerated()), id: \.offset) { _, button in
                    button
                }
            }
        }
    }

    private func transportButtons(bounds: CGSize) -> [AnyView] {
        var buttons: [AnyView] = [
            AnyView(Button {
                performPrimary()
            } label: {
                Image(systemName: primarySymbol)
                    .font(.system(size: 20, weight: .semibold))
                    .offset(x: primaryAction == .play ? 1 : 0)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(primaryLabel)),
            AnyView(iconButton(controller.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                               label: controller.isMuted ? "Unmute" : "Mute") { controller.toggleMute() }),
            AnyView(Button {
                interacted()
                panel = panel == .speed ? nil : .speed
            } label: {
                Text(ModulaVideoPlayerLogic.rateLabel(controller.rate))
                    .font(.subheadline.weight(.bold).monospacedDigit())
                    .fixedSize()
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Speed, \(ModulaVideoPlayerLogic.rateLabel(controller.rate))")),
            AnyView(Button {
                interacted()
                loops.toggle()
                HapticEngine.shared.play(.selection)
            } label: {
                VStack(spacing: 2) {
                    Image(systemName: loops ? "repeat.circle.fill" : "repeat")
                        .font(.system(size: 19, weight: .medium))
                    // Active is never colour alone: a dot under the glyph.
                    Circle().fill(loops ? Color.white : Color.clear).frame(width: 4, height: 4)
                }
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(loops ? "Loop, on" : "Loop, off")
            .accessibilityAddTraits(loops ? .isSelected : [])),
        ]
        if ModulaVideoPlayerLogic.showsFitFill(video: videoSize, in: bounds) {
            buttons.append(AnyView(iconButton(fillsScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                                              label: fillsScreen ? "Fit video" : "Fill screen") {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { fillsScreen.toggle() }
            }))
        }
        if hasMoreActions {
            buttons.append(AnyView(iconButton("ellipsis", label: "More video options") {
                panel = panel == .more ? nil : .more
            }))
        }
        return buttons
    }

    private func iconButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button {
            interacted()
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 19, weight: .medium))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var shareableFile: URL? {
        guard let file = controller.currentURL, file.isFileURL, shareGate != .blocked else { return nil }
        return file
    }

    /// The more panel exists only when something real is in it: proven
    /// captions, HLS quality, the mini player, or a gated share.
    private var hasMoreActions: Bool {
        ModulaVideoStreamLogic.showsCaptionsControl(hasCaptions: controller.hasCaptions)
            || controller.isAdaptiveStream
            || controller.currentURL != nil
            || shareableFile != nil
    }

    // MARK: Panels (custom glass, never a Menu under glass)

    @ViewBuilder
    private func panelView(_ panel: Panel, available: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            switch panel {
            case .speed:
                ForEach(ModulaVideoPlayerLogic.rates, id: \.self) { rate in
                    panelRow(title: rate == 1 ? "Normal" : ModulaVideoPlayerLogic.rateLabel(rate),
                             symbol: "gauge.with.dots.needle.33percent",
                             selected: controller.rate == rate) {
                        controller.setRate(rate)
                        self.panel = nil
                    }
                }
            case .more:
                AnyView(moreRows)
            }
        }
        .foregroundStyle(.white)
        .padding(8)
        .frame(width: min(300, ModulaVideoPlayerLogic.panelWidth(available: available)))
        .background {
            Color.clear.modulaGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous),
                                    interactive: false, neverClear: true)
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .transition(.opacity)
    }

    @ViewBuilder
    private var moreRows: some View {
        // Captions only once a legible track is proven to exist; the text is
        // the system's, at the person's own caption style.
        if ModulaVideoStreamLogic.showsCaptionsControl(hasCaptions: controller.hasCaptions) {
            panelRow(title: captionsOn ? "Captions on" : "Captions off",
                     symbol: "captions.bubble", selected: captionsOn) {
                captionsOn.toggle()
                controller.setCaptions(captionsOn)
                panel = nil
            }
        }
        // Quality only on a real adaptive stream, where the choice changes
        // the bytes; a progressive file gets no picker we cannot honour.
        if controller.isAdaptiveStream {
            ForEach([ModulaPreferences.VideoQuality.auto, .saver, .high], id: \.rawValue) { quality in
                panelRow(title: Self.qualityTitle(quality), symbol: "play.rectangle",
                         selected: (controller.streamQuality ?? ModulaPreferences.videoQuality) == quality) {
                    controller.setStreamQuality(quality)
                    panel = nil
                }
            }
        }
        if controller.currentURL != nil {
            panelRow(title: "Mini player", symbol: "rectangle.inset.bottomright.filled", selected: false) {
                // Close only when the dock really took the video; the title is
                // never the filename.
                if ModulaVideoDock.shared.dock(from: controller, title: "Video", aspect: dockAspect) {
                    onDismiss()
                } else {
                    panel = nil
                }
            }
        }
        if let file = shareableFile {
            panelRow(title: "Share video", symbol: "square.and.arrow.up", selected: false) {
                panel = nil
                PostSharing.run(shareGate, app: app, otherwise: { _ in
                    shareItem = PostSharing.explanation(for: shareGate).map(ShareSheetItem.init)
                }) { _ = PostSharing.presentSystemSheet(items: [file]) }
            }
        }
    }

    private static func qualityTitle(_ quality: ModulaPreferences.VideoQuality) -> String {
        switch quality {
        case .auto: "Quality: Auto"
        case .saver: "Quality: Data saver"
        case .high: "Quality: High"
        }
    }

    private var dockAspect: CGFloat {
        guard let size = videoSize, size.width > 0, size.height > 0 else { return 16.0 / 9.0 }
        return size.width / size.height
    }

    private func panelRow(title: String, symbol: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button {
            interacted()
            action()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: symbol).frame(width: 24)
                Text(title).font(.body.weight(selected ? .semibold : .regular))
                Spacer()
                if selected { Image(systemName: "checkmark").font(.subheadline.weight(.bold)) }
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The full-screen scrubber: elapsed and total inside the panel padding,
/// a slim track with played, buffered (every range, gaps kept) and
/// remaining kept distinct, a time bubble while dragging, the frame under
/// the finger and one precise seek on release through the shared engine,
/// and one adjustable VoiceOver element.
struct ModulaVideoTimeline: View {
    let controller: ModulaVideoPlaybackController
    @Binding var scrubbing: Bool
    var onInteract: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.modulaContrastTransparency) private var inAppContrastTransparency
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var dragging: Double?

    private var increasedContrast: Bool {
        ModulaGlassAccessibility.resolve(systemReduceTransparency: reduceTransparency,
                                         systemContrast: contrast,
                                         inApp: inAppContrastTransparency).increasedContrast
    }

    @ViewBuilder
    var body: some View {
        let fraction = min(max(dragging ?? controller.progress, 0), 1)
        let elapsed = fraction * controller.duration
        if dynamicTypeSize.isAccessibilitySize {
            // The times move under the track rather than squeezing it or
            // clipping at the panel edges.
            VStack(spacing: 0) {
                track(fraction: fraction, elapsed: elapsed)
                HStack {
                    elapsedText(elapsed)
                    Spacer()
                    totalText
                }
            }
        } else {
            HStack(spacing: 12) {
                elapsedText(elapsed)
                track(fraction: fraction, elapsed: elapsed)
                totalText
            }
        }
    }

    private func elapsedText(_ elapsed: Double) -> some View {
        Text(ModulaVideoPlayerLogic.elapsedClock(elapsed: elapsed, duration: controller.duration))
            .font(.footnote.monospacedDigit().weight(.semibold))
            .foregroundStyle(.white)
            .fixedSize()
            .accessibilityHidden(true)
    }

    /// Always the total, so a finished clip never reads "0:03 / 0:00".
    private var totalText: some View {
        Text(ModulaVideoPlayerLogic.clock(controller.duration))
            .font(.footnote.monospacedDigit().weight(.semibold))
            .foregroundStyle(.white.opacity(increasedContrast ? 1 : 0.72))
            .fixedSize()
            .accessibilityHidden(true)
    }

    private func track(fraction: Double, elapsed: Double) -> some View {
        GeometryReader { proxy in
            let width = max(proxy.size.width, 1)
            let height = ModulaVideoPlayerLogic.timelineTrackHeight(scrubbing: dragging != nil)
            let thumb: CGFloat = dragging == nil ? 13 : 18
            // Every capsule carries the track height itself and the thumb
            // is an overlay, so nothing can size the track by accident:
            // the first version's capsules had no height inside a ZStack
            // whose tallest child was the thumb, and drew a thick white
            // bar on the phone (2026-12-16).
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(increasedContrast ? 0.45 : 0.24))
                    .frame(width: width, height: height)
                ForEach(Array(controller.bufferedRanges.enumerated()), id: \.offset) { _, range in
                    Capsule().fill(.white.opacity(increasedContrast ? 0.72 : 0.5))
                        .frame(width: max(0, width * (range.upperBound - range.lowerBound)), height: height)
                        .offset(x: width * range.lowerBound)
                }
                Capsule().fill(.white)
                    .frame(width: width * fraction, height: height)
            }
            .frame(width: width, height: height)
            .overlay(alignment: .leading) {
                Circle().fill(.white)
                    .frame(width: thumb, height: thumb)
                    .shadow(color: .black.opacity(0.3), radius: 3, y: 1)
                    .offset(x: min(max(width * fraction - thumb / 2, 0), max(width - thumb, 0)))
            }
            .frame(maxHeight: .infinity)
            .overlay(alignment: .topLeading) {
                if dragging != nil {
                    Text(ModulaVideoPlayerLogic.elapsedClock(elapsed: elapsed, duration: controller.duration)
                         + " / " + ModulaVideoPlayerLogic.clock(controller.duration))
                        .font(.footnote.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background {
                            Color.clear.modulaGlass(in: Capsule(), interactive: false, neverClear: true)
                        }
                        .fixedSize()
                        .offset(x: min(max(width * fraction - 44, 0), max(width - 88, 0)), y: -34)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        onInteract()
                        scrubbing = true
                        let next = min(max(value.location.x / width, 0), 1)
                        dragging = next
                        controller.scrub(to: next)
                    }
                    .onEnded { value in
                        let next = min(max(value.location.x / width, 0), 1)
                        controller.seek(to: next)
                        dragging = nil
                        scrubbing = false
                        onInteract()
                        HapticEngine.shared.play(.selection)
                    }
            )
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: dragging == nil)
        }
        .frame(height: 44)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Video position")
        .accessibilityValue("\(ModulaVideoPlayerLogic.elapsedClock(elapsed: elapsed, duration: controller.duration)) of \(ModulaVideoPlayerLogic.clock(controller.duration))")
        .accessibilityAdjustableAction { direction in
            let step = ModulaVideoPlayerLogic.adjustableStep(duration: controller.duration)
            switch direction {
            case .increment: controller.skip(by: step)
            case .decrement: controller.skip(by: -step)
            @unknown default: break
            }
            onInteract()
        }
    }
}

struct ModulaPDFViewer: View {
    let attachment: ModulaAttachment
    var shareGate: ShareGate = .blocked
    var onDismiss: () -> Void
    @State private var download = AttachmentDownloadModel()
    @State private var startPage: Int?
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        Group {
            switch download.state {
            case .downloaded(let url):
                ModulaPDFImmersiveReader(url: url, key: attachment.id, title: attachment.displayName, startPage: startPage, shareGate: shareGate, onDismiss: onDismiss)
            case .downloading, .notDownloaded:
                ZStack { Color.black.ignoresSafeArea(); ProgressView("Preparing PDF…").tint(.white).foregroundStyle(.white) }
            case .failed(let message):
                NavigationStack {
                    ContentUnavailableView {
                        Label("PDF unavailable", systemImage: "doc.richtext")
                    } description: {
                        Text(message)
                    } actions: {
                        Button("Retry", systemImage: "arrow.clockwise") { download.retry(attachment, shareGate: shareGate, manager: app.attachmentDownloads) }
                            .buttonStyle(.modulaPrimary)
                    }
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done", action: onDismiss) } }
                }
            }
        }
        .task(id: attachment.id) {
            let page = PDFReaderStartPage.take(for: attachment.id)
            startPage = page > 0 ? page : nil
            download.prepare(attachment, downloadsRemote: true, shareGate: shareGate, manager: app.attachmentDownloads)
        }
        .onDisappear { download.cancel(attachment.id) }
    }
}

private struct PDFKitView: UIViewRepresentable {
    let url: URL
    @Binding var currentPage: Int
    @Binding var pageCount: Int

    func makeCoordinator() -> Coordinator { Coordinator(currentPage: $currentPage, pageCount: $pageCount) }

    func makeUIView(context: Context) -> PDFView {
        let view = PDFView()
        // Horizontal page swipe (page view controller) with native pinch zoom.
        view.displayMode = .singlePage
        view.displayDirection = .horizontal
        view.usePageViewController(true, withViewOptions: [UIPageViewController.OptionsKey.interPageSpacing: 16])
        view.displaysPageBreaks = true
        view.autoScales = true
        view.backgroundColor = .secondarySystemBackground
        context.coordinator.observe(view)
        return view
    }

    func updateUIView(_ view: PDFView, context: Context) {
        if view.document?.documentURL != url {
            view.document = PDFDocument(url: url)
            view.minScaleFactor = view.scaleFactorForSizeToFit
            view.maxScaleFactor = max(view.scaleFactorForSizeToFit * 5, 4)
            let count = view.document?.pageCount ?? 0
            DispatchQueue.main.async { pageCount = count }
        }
        guard let document = view.document, currentPage >= 0, currentPage < document.pageCount,
              let desired = document.page(at: currentPage), view.currentPage !== desired else { return }
        view.go(to: desired)
    }

    @MainActor
    final class Coordinator: NSObject {
        @Binding var currentPage: Int
        @Binding var pageCount: Int

        init(currentPage: Binding<Int>, pageCount: Binding<Int>) {
            _currentPage = currentPage
            _pageCount = pageCount
            super.init()
        }

        func observe(_ view: PDFView) {
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(pageChanged(_:)),
                name: .PDFViewPageChanged,
                object: view
            )
        }

        @objc private func pageChanged(_ notification: Notification) {
            guard let view = notification.object as? PDFView,
                  let document = view.document,
                  let page = view.currentPage else { return }
            currentPage = max(0, document.index(for: page))
            pageCount = document.pageCount
        }

        deinit { NotificationCenter.default.removeObserver(self) }
    }
}

struct ModulaDocumentPreview: View {
    let attachment: ModulaAttachment
    var shareGate: ShareGate = .blocked
    var onDismiss: () -> Void
    @State private var shareItem: ShareSheetItem?
    @State private var download = AttachmentDownloadModel()
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        NavigationStack {
            Group {
                switch download.state {
                case .downloaded(let url):
                    ModulaLocalFilePreview(url: url)
                case .downloading, .notDownloaded:
                    ProgressView("Preparing document…")
                case .failed(let message):
                    ContentUnavailableView {
                        Label("Preview unavailable", systemImage: "doc")
                    } description: {
                        Text(message)
                    } actions: {
                        Button("Retry", systemImage: "arrow.clockwise") {
                            download.retry(attachment, shareGate: shareGate, manager: app.attachmentDownloads)
                        }
                        .buttonStyle(.modulaPrimary)
                    }
                }
            }
            .navigationTitle(attachment.displayName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done", action: onDismiss) }
                if case .downloaded(let url) = download.state, shareGate != .blocked {
                    ToolbarItem(placement: .primaryAction) {
                        // A file goes to the iOS sheet, but a post's file
                        // only after the server post is established public.
                        Button {
                            PostSharing.run(shareGate, app: app, otherwise: { _ in
                                shareItem = PostSharing.explanation(for: shareGate).map(ShareSheetItem.init)
                            }) { _ = PostSharing.presentSystemSheet(items: [url]) }
                        } label: { Image(systemName: "square.and.arrow.up") }
                        .accessibilityLabel("Share document")
                    }
                }
            }
        }
        .modulaShareSheet(item: $shareItem)
        .task(id: attachment.id) { download.prepare(attachment, downloadsRemote: true, shareGate: shareGate, manager: app.attachmentDownloads) }
        .onDisappear { download.cancel(attachment.id) }
    }
}

/// What Modula's own preview can show, by the file itself. Pure so the
/// tests can pin that an archive or an unknown file is an honest
/// "no preview", never a system preview borrowed for its share door.
enum ModulaLocalFilePreviewKind: Equatable, Sendable {
    case image, video, audio, pdf, document, unsupported

    static func resolve(_ url: URL) -> Self {
        switch url.pathExtension.lowercased() {
        case "jpg", "jpeg", "png", "heic", "heif", "gif", "webp", "tiff", "bmp": .image
        case "mov", "mp4", "m4v": .video
        case "m4a", "mp3", "wav", "aac", "aiff", "caf", "flac": .audio
        case "pdf": .pdf
        case "doc", "docx", "ppt", "pptx", "xls", "xlsx", "rtf", "txt", "md",
             "markdown", "json", "csv", "tsv", "log", "pages", "numbers", "key": .document
        default: .unsupported
        }
    }
}

/// A local file, viewed inside Modula with no share door of its own.
/// QuickLook is deliberately not used anywhere a file's audience
/// matters: the system preview carries its own share button, and no
/// supported API removes it, so a followers-only or private file
/// would reach the iOS sheet unchecked. Sharing exists only where a
/// host adds it through `PostSharing.run`.
struct ModulaLocalFilePreview: View {
    let url: URL
    @State private var page = 0
    @State private var pageCount = 0
    @State private var player: AVPlayer?
    @State private var image: UIImage?
    @State private var failed = false

    var body: some View {
        Group {
            if failed {
                ContentUnavailableView("Preview unavailable", systemImage: ModulaSystemSymbol.validated("doc.questionmark", fallback: "doc"),
                                       description: Text("Modula could not show this file. It is still on this iPhone, and you can delete it."))
            } else {
                switch ModulaLocalFilePreviewKind.resolve(url) {
                case .pdf:
                    PDFKitView(url: url, currentPage: $page, pageCount: $pageCount)
                case .image:
                    if let image {
                        Image(uiImage: image).resizable().scaledToFit()
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ProgressView()
                    }
                case .video, .audio:
                    VideoPlayer(player: player)
                case .document:
                    ModulaLocalDocumentWebView(url: url) { failed = true }
                case .unsupported:
                    ContentUnavailableView("No preview for this file", systemImage: "doc",
                                           description: Text("Modula has no in-app preview for this kind of file yet. It is still on this iPhone, and you can delete it."))
                }
            }
        }
        .task(id: url) {
            failed = false
            switch ModulaLocalFilePreviewKind.resolve(url) {
            case .image:
                let url = url
                image = await Task.detached(priority: .userInitiated) {
                    (try? Data(contentsOf: url)).flatMap {
                        ModulaRemoteImageDecoder.downsample(data: $0, maximumPixelSize: 2_400)
                    }
                }.value
                failed = image == nil
            case .video, .audio:
                if player == nil { player = AVPlayer(url: url) }
            case .pdf, .document, .unsupported:
                break
            }
        }
        .onDisappear { player?.pause() }
    }
}

/// The preview in a sheet, with Share only when a source can be
/// checked — the same gate, and the same plain-words refusal, as
/// every other viewer.
struct ModulaLocalFilePreviewSheet: View {
    let url: URL
    let title: String
    var shareGate: ShareGate = .blocked
    var onDismiss: () -> Void
    @Environment(AppEnvironment.self) private var app
    @State private var shareItem: ShareSheetItem?

    var body: some View {
        NavigationStack {
            ModulaLocalFilePreview(url: url)
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Done", action: onDismiss) }
                    if shareGate != .blocked {
                        ToolbarItem(placement: .primaryAction) {
                            Button {
                                PostSharing.run(shareGate, app: app, otherwise: { _ in
                                    shareItem = PostSharing.explanation(for: shareGate).map(ShareSheetItem.init)
                                }) { _ = PostSharing.presentSystemSheet(items: [url]) }
                            } label: { Image(systemName: "square.and.arrow.up") }
                            .accessibilityLabel("Share file")
                        }
                    }
                }
        }
        .modulaShareSheet(item: $shareItem)
    }
}

/// An office or text document through WebKit's own rendering, locked
/// to the one file: no JavaScript, no stored website data, read access
/// to that file alone, and no navigation off the device.
private struct ModulaLocalDocumentWebView: UIViewRepresentable {
    let url: URL
    var onFailure: @MainActor () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(url: url, onFailure: onFailure) }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = false
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = context.coordinator
        view.allowsBackForwardNavigationGestures = false
        view.loadFileURL(url, allowingReadAccessTo: url)
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {
        guard context.coordinator.url != url else { return }
        context.coordinator.url = url
        view.loadFileURL(url, allowingReadAccessTo: url)
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate {
        var url: URL
        let onFailure: @MainActor () -> Void
        init(url: URL, onFailure: @escaping @MainActor () -> Void) {
            self.url = url
            self.onFailure = onFailure
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
            // Read access was granted to this file alone; a link in the
            // document never becomes a web navigation.
            decisionHandler(navigationAction.request.url?.isFileURL == true ? .allow : .cancel)
        }

        nonisolated func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            guard (error as NSError).code != NSURLErrorCancelled else { return }
            Task { @MainActor in self.onFailure() }
        }

        nonisolated func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            guard (error as NSError).code != NSURLErrorCancelled else { return }
            Task { @MainActor in self.onFailure() }
        }
    }
}

@MainActor @Observable
final class ModulaAudioPlayerState {
    private(set) var isPlaying = false
    private(set) var progress: Double = 0
    private var player: AVPlayer?
    private var observer: Any?

    func attach(url: URL) {
        guard (player?.currentItem?.asset as? AVURLAsset)?.url != url else { return }
        release()
        player = AVPlayer(url: url)
        if let player {
            observer = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.5, preferredTimescale: 600), queue: .main) { [weak self] time in
                guard let self, let duration = player.currentItem?.duration.seconds, duration.isFinite, duration > 0 else { return }
                Task { @MainActor in
                    self.progress = min(max(time.seconds / duration, 0), 1)
                }
            }
        }
    }

    func toggle() {
        guard let player else { return }
        if isPlaying {
            player.pause()
            proximity.stop()
        } else {
            // Settings → Audio → Voice playback speed applies to every audio player.
            player.defaultRate = ModulaPreferences.voicePlaybackSpeed
            player.play()
            player.rate = ModulaPreferences.voicePlaybackSpeed
            if ModulaPreferences.hapticOnPlay { HapticEngine.shared.play(.lightImpact) }
            if ModulaPreferences.raiseToListen { proximity.start() }
        }
        isPlaying.toggle()
    }

    @ObservationIgnored private let proximity = RaiseToListenRouter()

    func release() {
        proximity.stop()
        if let observer, let player { player.removeTimeObserver(observer) }
        observer = nil
        player?.pause()
        player = nil
        isPlaying = false
        progress = 0
    }
}

struct ModulaAudioViewer: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let attachment: ModulaAttachment
    /// No share door here, but the download still records its source.
    var shareGate: ShareGate = .blocked
    var onDismiss: () -> Void
    @State private var audio = ModulaAudioPlayerState()
    @State private var download = AttachmentDownloadModel()
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        NavigationStack {
            VStack(spacing: ModulaSpacing.lg) {
                Image(systemName: "waveform.circle.fill")
                    .font(.system(size: 112))
                    .foregroundStyle(ModulaColor.accent)
                Text(attachment.metadata.title ?? attachment.displayName).font(.title2.bold())
                if let creator = attachment.metadata.creator { Text(creator).foregroundStyle(.secondary) }
                ProgressView(value: audio.progress).tint(.primary)
                    .animation(reduceMotion ? nil : .linear(duration: 0.25), value: audio.progress)
                if case .failed(let message) = download.state {
                    ContentUnavailableView("Audio unavailable", systemImage: "waveform.badge.exclamationmark", description: Text(message))
                    Button("Retry", systemImage: "arrow.clockwise") { download.retry(attachment, shareGate: shareGate, manager: app.attachmentDownloads) }
                        .buttonStyle(.modulaSecondary)
                } else {
                    Button(audio.isPlaying ? "Pause" : "Play", systemImage: audio.isPlaying ? "pause.fill" : "play.fill") { audio.toggle() }
                    .buttonStyle(.modulaPrimary)
                    .contentTransition(ModulaEffectGate.reduceMotion(reduceMotion) ? .identity : .symbolEffect(.replace))
                    .disabled(playableURL == nil)
                }
            }
            .padding(ModulaSpacing.lg)
            .navigationTitle("Audio")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done", action: onDismiss) } }
        }
        .task(id: attachment.id) { download.prepare(attachment, downloadsRemote: true, shareGate: shareGate, manager: app.attachmentDownloads) }
        .onChange(of: download.state) { _, state in
            if case .downloaded(let url) = state {
                audio.attach(url: url)
                // Settings → Audio → Playback → "Autoplay previews".
                // Find 546: serious or critical heat stops the unasked
                // start; the Play button above still plays.
                if ModulaPreferences.allowsAudioAutoplayPreview(), !audio.isPlaying { audio.toggle() }
            }
        }
        .onDisappear { audio.release() }
    }

    private var playableURL: URL? {
        if case .downloaded(let url) = download.state { return url }
        return nil
    }
}

/// Settings → Audio → Voice → "Raise to listen".
/// While audio plays, the proximity sensor is armed; holding the phone to your ear
/// moves playback to the earpiece (only when microphone access was already granted —
/// iOS requires the play-and-record session for the receiver, and Modula never asks
/// for the microphone just for this). Lowering the phone returns to the speaker.
@MainActor
final class RaiseToListenRouter {
    private var token: NSObjectProtocol?

    func start() {
        guard token == nil else { return }
        UIDevice.current.isProximityMonitoringEnabled = true
        guard UIDevice.current.isProximityMonitoringEnabled else { return }
        token = NotificationCenter.default.addObserver(
            forName: UIDevice.proximityStateDidChangeNotification, object: nil, queue: .main
        ) { _ in
            Task { @MainActor in Self.route(toEar: UIDevice.current.proximityState) }
        }
    }

    func stop() {
        if let token { NotificationCenter.default.removeObserver(token) }
        token = nil
        if UIDevice.current.isProximityMonitoringEnabled {
            UIDevice.current.isProximityMonitoringEnabled = false
            Self.route(toEar: false)
        }
    }

    static func route(toEar: Bool) {
        let session = AVAudioSession.sharedInstance()
        if toEar {
            guard AVAudioApplication.shared.recordPermission == .granted else { return }
            try? session.setCategory(.playAndRecord, mode: .spokenAudio, options: [])
            try? session.overrideOutputAudioPort(.none)
        } else {
            try? session.setCategory(.playback, mode: .spokenAudio, options: [])
        }
        try? session.setActive(true)
    }
}


/// System AirPlay route picker, white on the dark video chrome.
struct ModulaAirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.tintColor = .white
        view.activeTintColor = .white
        view.prioritizesVideoDevices = true
        return view
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {}
}
