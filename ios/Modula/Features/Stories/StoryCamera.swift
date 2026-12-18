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

    /// The mode's own glyph in the rail and on the shutter.
    /// Every one names a mode that really runs: Boomerang is the
    /// forward/reverse export in StoryBoomerang, AR is ARKit world
    /// tracking and is only offered where the device supports it.
    var systemImage: String {
        switch self {
        case .text: "textformat"
        case .photo: "camera.fill"
        case .video: "video.fill"
        case .boomerang: "infinity"
        case .handsFree: "hand.raised.fill"
        case .ar: "arkit"
        case .layout: "rectangle.split.2x2"
        }
    }
}

/// CM7 pure camera decisions, kept value-typed so they can be tested
/// without a camera, a permission prompt or a phone.
enum StoryCameraLayout {
    static let minimumControl: CGFloat = 44
}

/// The mode rail: every capture mode's label in one row, the
/// selected mode resting at the centre of the bar under a fixed
/// highlight, in the pattern Apple's camera uses. The window
/// this replaces rested with three whole labels, but it read as
/// a fixed pill; the rail instead slides — the labels travel
/// under the finger, fade at the bar's ends so the slide is
/// discoverable, and on release the row snaps so the label
/// nearest the centre becomes the mode. All of the maths is
/// here, value-typed and tested: the view only draws what
/// these return. Tapping a label still selects it directly, so
/// the drag is never the only way to move.
enum StoryCameraModeRail {
    /// One mode's bay in the row. Wide enough for the longest
    /// label (HANDS-FREE) in full at the rail's type size, so
    /// no label is ever clipped by its own bay.
    static let slotWidth: CGFloat = 96

    /// Where the row rests for a selection: the selected
    /// label's centre exactly on the bar's centre.
    static func restingOffset(selectedIndex: Int, viewportWidth: CGFloat,
                              slotWidth: CGFloat = slotWidth) -> CGFloat {
        viewportWidth / 2 - slotWidth / 2 - CGFloat(selectedIndex) * slotWidth
    }

    /// How far the row follows the finger: freely while there
    /// is a mode that way, with resistance past either end, so
    /// the labels never promise a mode that is not there.
    static func dragOffset(translation: CGFloat, selectedIndex: Int, count: Int) -> CGFloat {
        guard count > 0 else { return 0 }
        let atStart = selectedIndex <= 0
        let atEnd = selectedIndex >= count - 1
        return (translation > 0 && atStart) || (translation < 0 && atEnd)
            ? translation * 0.25 : translation
    }

    /// The label nearest the bar's centre for a given row
    /// offset: the one the highlight names while the row is
    /// travelling, and the one a release selects.
    static func highlightedIndex(offset: CGFloat, count: Int, viewportWidth: CGFloat,
                                 slotWidth: CGFloat = slotWidth) -> Int {
        guard count > 0 else { return 0 }
        let index = ((viewportWidth / 2 - offset - slotWidth / 2) / slotWidth).rounded()
        return min(max(Int(index), 0), count - 1)
    }

    /// Where a released drag lands: the label nearest the
    /// centre once the finger's travel — and, on a flick, where
    /// the finger was heading — is counted. Never wraps, never
    /// leaves the row.
    static func targetIndex(translation: CGFloat, predicted: CGFloat,
                            selectedIndex: Int, count: Int,
                            slotWidth: CGFloat = slotWidth) -> Int {
        guard count > 0 else { return 0 }
        let travel = abs(predicted) > abs(translation) * 1.5 ? predicted : translation
        let steps = Int((-travel / slotWidth).rounded())
        return min(max(selectedIndex + steps, 0), count - 1)
    }

    /// The ends fade only when the row can actually slide: a
    /// rail that fits whole has nothing to hint at.
    static func fadesEdges(count: Int, viewportWidth: CGFloat,
                           slotWidth: CGFloat = slotWidth) -> Bool {
        CGFloat(count) * slotWidth > viewportWidth + 1
    }
}

/// Which modes the shutter can step between, and the single
/// step a preview swipe takes through them. Create and Layout
/// are routes out of the camera, not capture modes, so they
/// live in the glass dock at the side and this only ever holds
/// modes the shutter can really fire — a swipe can never eject
/// somebody into a text story. The rail at the bottom draws
/// the same list (StoryCameraModeRail) and remains tappable,
/// so a step is never the only way to move either.
enum StoryCameraModeCarousel {
    static func captureModes(from modes: [StoryCaptureMode]) -> [StoryCaptureMode] {
        modes.filter { $0 != .text && $0 != .layout }
    }

    /// One step, never a wrap and never past the end: the last
    /// mode stays the last mode, exactly as the labels show.
    static func stepped(_ modes: [StoryCaptureMode], from selected: StoryCaptureMode,
                        by step: Int) -> StoryCaptureMode? {
        guard step != 0, let index = modes.firstIndex(of: selected) else { return nil }
        let next = index + (step > 0 ? 1 : -1)
        guard modes.indices.contains(next) else { return nil }
        return modes[next]
    }
}

/// What one swipe across the preview means, decided in one place
/// so the gestures can never fight: a still finger is tap to
/// focus, two fingers are pinch zoom, and a travelling finger is
/// this. In Photo a horizontal swipe steps the real Core Image
/// filter (the Filters button and tray remain); in the recording
/// modes, where no filter may be promised over a raw file, the
/// same swipe steps the mode (the rail labels remain). A still
/// finger held is the focus lock, and a vertical slide begun
/// on the reticle is the exposure drag; neither is a swipe. A
/// vertical swipe in Photo opens and closes the trays. Nothing
/// here fires while recording or while a pinch is (or just was)
/// under the fingers, and a mode step never fires while a
/// countdown or recorded clips lock the mode.
enum StoryCameraSwipeAction: Equatable {
    case filter(step: Int)
    case mode(step: Int)
    case showFilters
    case hideTrays
}

enum StoryCameraSwipePolicy {
    static func action(translation: CGSize, mode: StoryCaptureMode,
                       isRecording: Bool, modeLocked: Bool,
                       pinching: Bool) -> StoryCameraSwipeAction? {
        guard !isRecording, !pinching else { return nil }
        let width = translation.width
        let height = translation.height
        if abs(width) >= 40, abs(width) > abs(height) * 1.5 {
            let step = width < 0 ? 1 : -1
            switch mode {
            case .photo: return .filter(step: step)
            case .video, .boomerang, .handsFree:
                return modeLocked ? nil : .mode(step: step)
            case .text, .ar, .layout: return nil
            }
        }
        if abs(height) >= 52, abs(height) > abs(width) * 1.5, mode == .photo {
            return height < 0 ? .showFilters : .hideTrays
        }
        return nil
    }

    /// One filter step, clamped at the ends of the catalogue
    /// rather than wrapping silently from the last look to none.
    static func steppedID(_ ids: [String], from current: String, by step: Int) -> String? {
        guard step != 0, let index = ids.firstIndex(of: current) else { return nil }
        let next = index + (step > 0 ? 1 : -1)
        guard ids.indices.contains(next) else { return nil }
        return ids[next]
    }
}

/// The visible zoom stops beside the pinch. The stops come from
/// the live device's own ceiling (capped where the engine caps
/// the pinch), so no button ever promises a zoom this lens does
/// not have, and a lens that only reaches a little still gets a
/// real second stop instead of a lonely 1×.
enum StoryCameraZoom {
    static let ceiling: CGFloat = 10

    static func stops(maxZoom: CGFloat) -> [CGFloat] {
        guard maxZoom.isFinite else { return [1] }
        let cap = min(max(maxZoom, 1), ceiling)
        var stops: [CGFloat] = [1, 2, 5, 10].filter { $0 <= cap + 0.001 }
        if stops == [1], cap > 1.05 { stops.append(cap) }
        return stops
    }

    static func isSelected(stop: CGFloat, zoom: CGFloat) -> Bool {
        abs(stop - zoom) < 0.08
    }

    static func label(_ zoom: CGFloat) -> String {
        zoom == zoom.rounded() ? "\(Int(zoom))×" : String(format: "%.1f×", zoom)
    }
}

/// Which chrome the capture stage may honestly draw. `blocked`
/// (starting, refused or unavailable) never offers a shutter,
/// but it never traps either: the library is always there, plus
/// the non-camera modes this stage was allowed (Create, Layout).
enum StoryCameraChrome: Equatable {
    case live
    case blocked(nonCameraModes: [StoryCaptureMode])
}

/// What the camera can honestly offer in each mode. Recorded
/// video taps the raw capture session, so a preview filter or
/// effect would be missing from the file: filters and effects
/// are offered only where the captured output really carries
/// them (photo), never dressed up over a raw recording.
enum StoryCameraAvailability {
    static func offersFiltersAndEffects(mode: StoryCaptureMode) -> Bool { mode == .photo }

    /// The shutter is live only once a real frame exists to
    /// capture (the AR sessions own their own snapshot).
    static func captureReady(mode: StoryCaptureMode, isReady: Bool, hasFrame: Bool, usesAREffect: Bool) -> Bool {
        if mode == .ar || usesAREffect { return true }
        return isReady && hasFrame
    }

    /// A face effect with no face in frame must say so, not sit
    /// silently doing nothing. A Forge face glyph leaves the
    /// built-in effect at none, so it carries its own title here
    /// and gets the same honest hint.
    static func faceHint(effect: StoryCameraEffect, faceCount: Int,
                         forgeFaceTitle: String? = nil) -> String? {
        guard faceCount == 0 else { return nil }
        if effect.needsFaces {
            return "No face yet — \(effect.title) appears when the camera sees one"
        }
        guard let title = forgeFaceTitle?.trimmingCharacters(in: .whitespacesAndNewlines),
              !title.isEmpty else { return nil }
        return "No face yet — \(title) appears when the camera sees one"
    }

    /// Starting, refused or unavailable: no shutter, rail or mode
    /// strip pretending to work over a black screen — but a person
    /// who refuses camera access, or whose camera never starts,
    /// can still pick from the library or make a text or layout
    /// story. The AR sessions own their own camera, so they stay
    /// live here exactly as before.
    static func chrome(mode: StoryCaptureMode, denied: Bool, unavailable: Bool,
                       hasFrame: Bool, usesAREffect: Bool,
                       allowedModes: [StoryCaptureMode]?) -> StoryCameraChrome {
        guard mode != .ar, !usesAREffect, denied || unavailable || !hasFrame else { return .live }
        return .blocked(nonCameraModes: [StoryCaptureMode.text, .layout].filter {
            allowedModes?.contains($0) ?? true
        })
    }
}

/// The camera's one chrome treatment: real Liquid Glass, the
/// shared kit's regular glass with its specular rim, tinted dark
/// and resolved in the dark scheme so white labels stay readable
/// over a bright preview, in a light app, under Reduce
/// Transparency (the kit's opaque dark surface) and before
/// iOS 26 (the dark material). Never the flat dark pill this
/// replaced, and never clear glass under real text. A selected
/// control is the one solid thing in the camera — a white disc
/// or capsule with black ink — so state reads at a glance
/// instead of as a slightly different transparency.
private extension View {
    func storyCameraGlass(in shape: some Shape, active: Bool = false,
                          interactive: Bool = true) -> some View {
        Group {
            if active {
                background(Color.white, in: shape)
                    .overlay { shape.stroke(Color.white.opacity(0.65), lineWidth: 0.8) }
            } else {
                modulaGlass(in: shape, interactive: interactive,
                            tint: .black.opacity(0.62), specular: true, neverClear: true)
            }
        }
        .environment(\.colorScheme, .dark)
    }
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

/// What one tap-to-focus request actually did on the device.
/// The reticle is drawn the moment the finger lands, in an
/// aiming state; it firms up only for .applied, and a refusal
/// removes it and says why, so the drawing can never stand as
/// a claim the camera did not keep.
enum StoryCameraFocusOutcome: Equatable, Sendable {
    case applied(focused: Bool, exposed: Bool)
    /// Neither a focus nor an exposure point of interest exists
    /// on this camera.
    case unsupported
    /// No matching live device, or it would not lock for
    /// configuration (for example mid flip).
    case unavailable
}

/// What one long-press lock request actually did on the
/// device, reported as plainly as the focus outcome: the
/// halves the device really locked, or that this camera
/// cannot lock at all.
enum StoryCameraLockOutcome: Equatable, Sendable {
    case locked(focus: Bool, exposure: Bool)
    /// Neither a focus lock nor an exposure lock exists on
    /// this camera.
    case unsupported
    /// No matching live device, or it would not lock for
    /// configuration (for example mid flip).
    case unavailable
}

/// The words a lock carries. A fixed-focus front camera can
/// lock its exposure but not its focus, so the halves are
/// named separately rather than the label claiming a lock
/// the device never made.
enum StoryCameraFocusLock {
    static func label(focus: Bool, exposure: Bool) -> String? {
        switch (focus, exposure) {
        case (true, true): return "AE/AF LOCKED"
        case (true, false): return "AF LOCKED"
        case (false, true): return "AE LOCKED"
        case (false, false): return nil
        }
    }
}

/// The exposure drag beside the reticle: slide up to
/// brighten, down to darken, Apple's sun pattern. Pure
/// maths, so the drag the finger makes and the bias the
/// device gets can be pinned without a camera: the full
/// travel is worth two stops from where the drag started,
/// and the result never leaves the live device's own bias
/// range.
enum StoryCameraExposureDrag {
    /// Points of vertical travel worth the full two stops.
    static let travel: CGFloat = 140
    static let span: Float = 2

    static func bias(start: Float, translationY: CGFloat, range: ClosedRange<Float>) -> Float {
        let delta = Float(-translationY / travel) * span
        return min(max(start + delta, range.lowerBound), range.upperBound)
    }

    /// Whether a preview drag began on the reticle's patch:
    /// the only drags the exposure slide may claim, so a
    /// travelling finger anywhere else keeps its swipe
    /// meaning (filters, modes, trays).
    static func claims(start: CGPoint, reticle: CGPoint) -> Bool {
        abs(start.x - reticle.x) <= 72 && abs(start.y - reticle.y) <= 92
    }

    /// The readout beside the sun while a bias is dialled
    /// in: a signed stop count, and nothing at rest.
    static func label(bias: Float) -> String? {
        guard abs(bias) >= 0.05 else { return nil }
        return String(format: "%+.1f", bias)
    }
}

/// Tap-to-focus coordinate conversion for this camera.
///
/// There is no AVCaptureVideoPreviewLayer to ask: the preview is
/// the sample-buffer frame the engine publishes, already filtered,
/// drawn aspect-fill in SwiftUI. So the conversion the preview
/// layer would do is done here, in the open, and unit-tested:
///
/// 1. Undo the aspect-fill crop. The frame is scaled to cover the
///    preview and centred, so one axis overflows; a tap maps into
///    the visible window of the frame, never to the cropped-away
///    edges.
/// 2. Move from the delivered frame to the device point of
///    interest, which AVFoundation always expresses in the
///    unrotated landscape sensor image (0,0 top-left, 1,1
///    bottom-right, home button on the right) however the
///    connection is rotated. This engine rotates its connections
///    90 degrees, so a portrait frame point (x, y) is the sensor
///    point (y, 1 - x) on the back camera. The front connection
///    is additionally mirrored for the selfie preview, which
///    flips the frame x first, giving (y, x).
///
/// Zoom needs no extra term: videoZoomFactor is applied by the
/// device before the frame is delivered, and the point of
/// interest is relative to that delivered picture area, so
/// applying the zoom crop again here would crop twice. The lens
/// is always the wide-angle camera (no virtual device), so no
/// lens switch can change the field of view underneath a tap.
///
/// If a connection ever refused the 90-degree rotation the frame
/// would arrive landscape, already in sensor orientation; that
/// case maps straight through (front still un-mirrored) rather
/// than pretending the frame is portrait.
enum StoryCameraFocusPoint {
    static func devicePoint(tap: CGPoint, previewSize: CGSize, frameSize: CGSize, position: AVCaptureDevice.Position) -> CGPoint? {
        guard previewSize.width > 0, previewSize.height > 0,
              frameSize.width > 0, frameSize.height > 0,
              tap.x.isFinite, tap.y.isFinite else { return nil }
        // Aspect-fill: same scale and centring scaledToFill uses,
        // and the same maths StoryFaceDecorations positions with.
        let scale = max(previewSize.width / frameSize.width, previewSize.height / frameSize.height)
        let displayed = CGSize(width: frameSize.width * scale, height: frameSize.height * scale)
        let origin = CGPoint(x: (previewSize.width - displayed.width) / 2,
                             y: (previewSize.height - displayed.height) / 2)
        let x = min(max((tap.x - origin.x) / displayed.width, 0), 1)
        let y = min(max((tap.y - origin.y) / displayed.height, 0), 1)
        if frameSize.height >= frameSize.width {
            // Portrait frame from the 90-degree connection.
            return position == .front ? CGPoint(x: y, y: x) : CGPoint(x: y, y: 1 - x)
        }
        // Unrotated landscape frame: already the sensor image.
        return position == .front ? CGPoint(x: 1 - x, y: y) : CGPoint(x: x, y: y)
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
    /// The live lens's own zoom ceiling, read from the device
    /// once it is configured. 1 until then, so no zoom stop is
    /// drawn for a lens nobody has asked yet.
    @Published var maxZoom: CGFloat = 1
    /// The live lens's own exposure-bias range, read from the
    /// device once it is configured, so the reticle's sun drag
    /// never promises a stop this lens cannot give. The
    /// default is the range most lenses report, replaced by
    /// the real one at configure time.
    @Published var exposureBiasRange: ClosedRange<Float> = -2...2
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
            let limit = min(device.activeFormat.videoMaxZoomFactor, StoryCameraZoom.ceiling)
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

    /// Tap to focus, for real: set the focus and exposure points
    /// of interest on the live device and re-apply a focus and
    /// exposure mode, which is what makes the device act on the
    /// new point (setting the point alone starts nothing).
    /// Continuous modes are preferred so the camera keeps the
    /// tapped subject sharp and metered while it or the phone
    /// moves, including during a recording, instead of locking
    /// onto whatever was there for one instant; one-shot modes
    /// are the fallback where continuous is unsupported.
    ///
    /// The expected position is checked on the session queue, so
    /// a tap that raced a camera flip can never land on the other
    /// lens. The caller draws its aiming reticle at once and
    /// firms it up — or removes it — from the outcome this
    /// returns, so the confirmed state never claims more than
    /// the device did.
    func focus(at point: CGPoint, position: AVCaptureDevice.Position) async -> StoryCameraFocusOutcome {
        await withCheckedContinuation { continuation in
            sessionQueue.async { [weak self] in
                guard let self, let device = self.device, device.position == position else {
                    continuation.resume(returning: .unavailable)
                    return
                }
                continuation.resume(returning: Self.applyFocus(point, to: device))
            }
        }
    }

    private nonisolated static func applyFocus(_ point: CGPoint, to device: AVCaptureDevice) -> StoryCameraFocusOutcome {
        let focusMode: AVCaptureDevice.FocusMode? =
            device.isFocusPointOfInterestSupported && device.isFocusModeSupported(.continuousAutoFocus) ? .continuousAutoFocus
            : device.isFocusPointOfInterestSupported && device.isFocusModeSupported(.autoFocus) ? .autoFocus
            : nil
        let exposureMode: AVCaptureDevice.ExposureMode? =
            device.isExposurePointOfInterestSupported && device.isExposureModeSupported(.continuousAutoExposure) ? .continuousAutoExposure
            : device.isExposurePointOfInterestSupported && device.isExposureModeSupported(.autoExpose) ? .autoExpose
            : nil
        guard focusMode != nil || exposureMode != nil else { return .unsupported }
        guard (try? device.lockForConfiguration()) != nil else { return .unavailable }
        defer { device.unlockForConfiguration() }
        if let focusMode {
            device.focusPointOfInterest = point
            device.focusMode = focusMode
        }
        if let exposureMode {
            device.exposurePointOfInterest = point
            device.exposureMode = exposureMode
        }
        // A new point is a new reading: any bias dialled in
        // beside the old reticle is centred again, so the sun
        // never biases a subject nobody dialled it in for.
        // Setting a point also ends any lock on either half —
        // the modes above are the continuous ones — which is
        // what makes a fresh tap the way out of a lock.
        device.setExposureTargetBias(0, completionHandler: nil)
        return .applied(focused: focusMode != nil, exposed: exposureMode != nil)
    }

    /// Dial in an exposure bias on the live device, clamped
    /// to its own range: the sun drag beside the reticle. The
    /// point of interest is untouched — the bias shifts how
    /// the device meters wherever it is already looking.
    func setExposureBias(_ bias: Float, position: AVCaptureDevice.Position) {
        sessionQueue.async { [weak self] in
            guard let self, let device = self.device, device.position == position,
                  (try? device.lockForConfiguration()) != nil else { return }
            defer { device.unlockForConfiguration() }
            let clamped = min(max(bias, device.minExposureTargetBias), device.maxExposureTargetBias)
            device.setExposureTargetBias(clamped, completionHandler: nil)
        }
    }

    /// Long press: lock focus and exposure at a point. The
    /// point is driven to first with the one-shot modes, the
    /// wait for the lens to settle happens on the session
    /// queue, and only then are the halves that support it
    /// switched to locked — so the label the caller shows is
    /// a lock the device really holds, at the point the
    /// finger chose. A half with no lock, or no auto mode to
    /// drive it to the point, is simply not locked, and the
    /// outcome says which halves were.
    func lockFocus(at point: CGPoint, position: AVCaptureDevice.Position) async -> StoryCameraLockOutcome {
        await withCheckedContinuation { continuation in
            sessionQueue.async { [weak self] in
                guard let self, let device = self.device, device.position == position else {
                    continuation.resume(returning: .unavailable)
                    return
                }
                Self.beginLock(point, on: device, queue: self.sessionQueue,
                               deadline: Date().addingTimeInterval(1.5),
                               continuation: continuation)
            }
        }
    }

    private nonisolated static func beginLock(_ point: CGPoint, on device: AVCaptureDevice,
                                              queue: DispatchQueue, deadline: Date,
                                              continuation: CheckedContinuation<StoryCameraLockOutcome, Never>) {
        let focusLockable = device.isFocusPointOfInterestSupported && device.isFocusModeSupported(.locked)
            && (device.isFocusModeSupported(.autoFocus) || device.isFocusModeSupported(.continuousAutoFocus))
        let exposureLockable = device.isExposurePointOfInterestSupported && device.isExposureModeSupported(.locked)
            && (device.isExposureModeSupported(.autoExpose) || device.isExposureModeSupported(.continuousAutoExposure))
        guard focusLockable || exposureLockable else {
            continuation.resume(returning: .unsupported)
            return
        }
        guard (try? device.lockForConfiguration()) != nil else {
            continuation.resume(returning: .unavailable)
            return
        }
        if focusLockable {
            device.focusPointOfInterest = point
            device.focusMode = device.isFocusModeSupported(.autoFocus) ? .autoFocus : .continuousAutoFocus
        }
        if exposureLockable {
            device.exposurePointOfInterest = point
            device.exposureMode = device.isExposureModeSupported(.autoExpose) ? .autoExpose : .continuousAutoExposure
        }
        // A lock starts centred, as a fresh focus point does:
        // a bias dialled in earlier must not be frozen into
        // the locked exposure while the reticle reads zero.
        device.setExposureTargetBias(0, completionHandler: nil)
        device.unlockForConfiguration()
        settleLock(on: device, focus: focusLockable, exposure: exposureLockable,
                   queue: queue, deadline: deadline, continuation: continuation)
    }

    /// Wait for the device to finish travelling to the point,
    /// then hold it there. The poll rides the session queue,
    /// behind the same queue as every other device change;
    /// the deadline means a lens that hunts still locks where
    /// it rests rather than the press being ignored.
    private nonisolated static func settleLock(on device: AVCaptureDevice, focus: Bool, exposure: Bool,
                                               queue: DispatchQueue, deadline: Date,
                                               continuation: CheckedContinuation<StoryCameraLockOutcome, Never>) {
        let settled = (!focus || !device.isAdjustingFocus) && (!exposure || !device.isAdjustingExposure)
        guard settled || Date() >= deadline else {
            queue.asyncAfter(deadline: .now() + 0.06) {
                settleLock(on: device, focus: focus, exposure: exposure,
                           queue: queue, deadline: deadline, continuation: continuation)
            }
            return
        }
        guard (try? device.lockForConfiguration()) != nil else {
            continuation.resume(returning: .unavailable)
            return
        }
        if focus { device.focusMode = .locked }
        if exposure { device.exposureMode = .locked }
        device.unlockForConfiguration()
        continuation.resume(returning: .locked(focus: focus, exposure: exposure))
    }

    /// Give the exposure half of a lock back to the device at
    /// the same point — the sun drag does this, because a
    /// locked exposure cannot be biased. Focus stays locked;
    /// exposure meters continuously from the reticle again.
    func unlockExposure(at point: CGPoint, position: AVCaptureDevice.Position) {
        sessionQueue.async { [weak self] in
            guard let self, let device = self.device, device.position == position,
                  device.isExposurePointOfInterestSupported,
                  (try? device.lockForConfiguration()) != nil else { return }
            defer { device.unlockForConfiguration() }
            device.exposurePointOfInterest = point
            if device.isExposureModeSupported(.continuousAutoExposure) {
                device.exposureMode = .continuousAutoExposure
            } else if device.isExposureModeSupported(.autoExpose) {
                device.exposureMode = .autoExpose
            }
        }
    }

    /// A locked mark that goes away (a flip, a mode change)
    /// must not leave the device locked with nothing on
    /// screen to say so: both halves return to the centre,
    /// continuously, exactly as a restarted session begins.
    func unlockToCentre(position: AVCaptureDevice.Position) {
        sessionQueue.async { [weak self] in
            guard let self, let device = self.device, device.position == position else { return }
            _ = Self.applyFocus(CGPoint(x: 0.5, y: 0.5), to: device)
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
            // A restarted session starts from the centre again: a
            // point of interest tapped on the other lens, or before
            // the restart, must not silently keep biasing focus and
            // exposure with no reticle anywhere to say so. The
            // device objects are the system's and can carry the old
            // point across configurations, so this is explicit.
            _ = Self.applyFocus(CGPoint(x: 0.5, y: 0.5), to: device)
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
            // The format is settled after the commit, so this is
            // the ceiling the pinch and the zoom stops share.
            let ceiling = min(device.activeFormat.videoMaxZoomFactor, StoryCameraZoom.ceiling)
            let biasRange = device.minExposureTargetBias...device.maxExposureTargetBias
            DispatchQueue.main.async {
                self.unavailable = nil
                self.isReady = true
                self.maxZoom = ceiling
                self.exposureBiasRange = biasRange
            }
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
            let smooth = image.clampedToExtent().applyingGaussianBlur(sigma: 9).cropped(to: extent)
                .applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0.55)])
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

/// One focus mark: where the finger landed, and the state
/// the device has actually reached there. The mark is drawn
/// the moment the finger lands, still `confirmed == false` —
/// the aiming state — and firms up only when the device
/// accepts the point. `focused` stays false where the device
/// could only meter exposure (a fixed-focus front camera),
/// so the mark never claims a focus it never made. A lock
/// fills the halves the device really locked, and the bias
/// is the exposure the sun drag has dialled in.
private struct StoryCameraFocusMark: Equatable {
    let id: UUID
    let point: CGPoint
    var confirmed = false
    var focused = false
    var lockedFocus = false
    var lockedExposure = false
    var bias: Float = 0
    var isLocked: Bool { lockedFocus || lockedExposure }
    var lockLabel: String? { StoryCameraFocusLock.label(focus: lockedFocus, exposure: lockedExposure) }
}

/// The focus reticle. It appears on the tapped spot at once,
/// pale while the device answers, settles from slightly wide
/// onto the spot as it firms up, and is removed by the stage
/// about a second later — unless it is locked, in which case
/// it stays, carrying its LOCKED label, until the lock is
/// released. Under Reduce Motion it simply appears and
/// fades, with no scale.
private struct StoryCameraFocusReticle: View {
    let mark: StoryCameraFocusMark
    let biasRange: ClosedRange<Float>
    let motion: ModulaMotionPolicy
    @State private var settled = false

    /// How far the sun rides from the reticle's centre: up
    /// as the picture brightens, down as it darkens, scaled
    /// by the wider half of the lens's own bias range.
    private var sunTravel: CGFloat {
        let half = max(abs(biasRange.lowerBound), abs(biasRange.upperBound))
        guard half > 0 else { return 0 }
        return CGFloat(mark.bias / half) * -34
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.white, lineWidth: 2)
                .frame(width: 76, height: 76)
            Circle().fill(Color.white).frame(width: 5, height: 5)
            // The sun rides the reticle's right edge: at rest
            // for an exposure-only mark, as it always was, and
            // travelling with the dialled bias otherwise, with
            // the stop count beside it while a bias is in.
            if mark.confirmed, !mark.focused || mark.bias != 0 {
                HStack(spacing: 3) {
                    Image(systemName: "sun.max.fill")
                        .font(.system(size: 13, weight: .semibold))
                    if let label = StoryCameraExposureDrag.label(bias: mark.bias) {
                        Text(label)
                            .font(.system(size: 11, weight: .bold).monospacedDigit())
                    }
                }
                .foregroundStyle(.white)
                .offset(x: 52, y: sunTravel)
            }
            if let lockLabel = mark.lockLabel {
                Text(lockLabel)
                    .font(.system(size: 10, weight: .heavy))
                    .kerning(0.6)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.black.opacity(0.55), in: Capsule())
                    .offset(y: 54)
            }
        }
        .shadow(color: .black.opacity(0.55), radius: 3, y: 1)
        .opacity(mark.confirmed ? 1 : 0.55)
        .scaleEffect(settled || motion.isReduced ? 1 : 1.32)
        .position(mark.point)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            withAnimation(motion.animation(.spring(response: 0.3, dampingFraction: 0.72))) { settled = true }
        }
    }
}

/// Full-bleed capture surface: Liquid Glass dock, zoom stops,
/// shutter and mode rail over the live preview, with a
/// visible control for every gesture (tap to focus, double tap
/// to flip, pinch to zoom, swipe for filters, modes and trays).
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
    @State private var showsFilters = false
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
    // A pinch's travelling finger must never also land as a
    // filter or mode swipe when the fingers lift, whichever
    // gesture SwiftUI ends first.
    @State private var swipeSuppressedUntil = Date.distantPast
    // The mode rail's travel under the finger, the preview's
    // size (so the dock's Focus control can place a real
    // reticle in the centre), and the filter a swipe just
    // landed on.
    @State private var railDragOffset: CGFloat = 0
    @State private var previewSize: CGSize = .zero
    @State private var filterNotice: String?
    @State private var filterNoticeTask: Task<Void, Never>?
    // Tap to focus: the confirmed mark, an honest notice when a
    // camera cannot do it, and the one task that owns both so a
    // newer tap always replaces the older mark cleanly.
    @State private var focusMark: StoryCameraFocusMark?
    @State private var focusNotice: String?
    @State private var focusTask: Task<Void, Never>?
    // The mark's device-space point (the sun drag hands it back
    // when it takes the exposure out of a lock), when the last
    // lock landed (so the lock's own finger lifting is not read
    // as a fresh tap), the long-press timer and its engine
    // call, and the sun drag's starting bias.
    @State private var focusDevicePoint: CGPoint?
    @State private var focusLockedAt: Date?
    @State private var focusLockTask: Task<Void, Never>?
    @State private var lockApplyTask: Task<Void, Never>?
    @State private var pressStartPoint: CGPoint?
    @State private var pressStill = false
    @State private var exposureDragStartBias: Float?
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
            if !canVideo, item == .video || item == .boomerang || item == .handsFree { return false }
            if item == .ar, !StoryARController.isSupported { return false }
            return true
        }
    }

    /// What the rail and the preview swipe step between: capture modes only.
    /// Create and Layout stay visible in the side dock.
    private var captureModes: [StoryCaptureMode] {
        StoryCameraModeCarousel.captureModes(from: modes)
    }

    /// No mode change, by tap or swipe, while a recording, a
    /// countdown or recorded clips own the camera.
    private var modeLocked: Bool {
        engine.isRecording || countdown != nil || !clips.isEmpty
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
                    .simultaneousGesture(previewSwipeGesture)
                    .simultaneousGesture(TapGesture(count: 2).onEnded { flipCamera() })
            }
            if merging {
                ProgressView("Joining clips…").tint(.white).foregroundStyle(.white)
                    .padding(18)
                    .storyCameraGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous),
                                      interactive: false)
            }
            if screenFlash { Color.white.ignoresSafeArea().transition(.opacity) }
            if let countdown {
                Text("\(countdown)")
                    .font(.system(size: 110, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.45), radius: 14)
                    .contentTransition(motion.isReduced ? .identity : .numericText(countsDown: true))
                    .accessibilityLabel("Capturing in \(countdown)")
                    // Focusing during the countdown is exactly when
                    // people reach for it; the number never eats
                    // the tap underneath it.
                    .allowsHitTesting(false)
            }
            if let focusNotice {
                Text(focusNotice)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .storyCameraGlass(in: Capsule(), interactive: false)
                    .padding(.horizontal, 14)
                    .padding(.top, 92)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .allowsHitTesting(false)
                    .transition(.opacity)
                    .accessibilityIdentifier("story.camera.focusNotice")
            }
            if let filterNotice {
                // The look a swipe just landed on, named in glass
                // over the preview it changed — never a silent
                // colour shift somebody has to guess at.
                Text(filterNotice)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .storyCameraGlass(in: Capsule(), interactive: false)
                    .allowsHitTesting(false)
                    .transition(motion.transition(.opacity))
                    .accessibilityIdentifier("story.camera.filterNotice")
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
        .onDisappear { countdownTask?.cancel(); holdTask?.cancel(); focusTask?.cancel(); focusLockTask?.cancel(); lockApplyTask?.cancel(); filterNoticeTask?.cancel(); engine.stop(); arEffect.stop() }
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
                    do {
                        onVideo(try await StoryBoomerang.make(from: url))
                    } catch {
                        // The loop is real or it is named as failed:
                        // the raw clip is never handed over dressed
                        // as a boomerang.
                        app.navigation.flash("Couldn’t loop that clip — using it as recorded", symbol: "infinity")
                        onVideo(url)
                    }
                }
            } else {
                onVideo(url)
            }
        }
        .onChange(of: engine.position) { _, _ in
            // The engine recentres the new lens; no mark from the
            // old one may survive the flip.
            clearFocusMark()
        }
        .onChange(of: mode) { old, new in
            clearFocusMark()
            filterNoticeTask?.cancel()
            filterNotice = nil
            if usesAREffect { return }
            if !StoryCameraAvailability.offersFiltersAndEffects(mode: new) {
                // A recording would drop the look, so it leaves
                // with the mode instead of previewing a lie.
                showsEffects = false
                showsFilters = false
                if selectedEffect != .none { selectedEffect = .none }
                effect = .none
                filterID = "none"
            }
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
            Group {
                ModulaSheet(sizing: .form) {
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
            }
            .modulaSheetStyle()
        }
        .animation(motion.animation(.snappy(duration: 0.22)), value: showsEffects)
        .animation(motion.animation(.snappy(duration: 0.22)), value: showsFilters)
        .animation(motion.animation(.snappy(duration: 0.2)), value: engine.isRecording)
        .accessibilityIdentifier("story.camera")
    }

    // MARK: Preview

    @ViewBuilder
    private var preview: some View {
        if engine.denied {
            notice("Camera access is off", message: "Allow camera access in Settings to take photos and video, or use the options below.", symbol: "camera.fill", settings: true)
        } else if let message = engine.unavailable {
            notice(message, message: "You can still use the options below, or close this and try again.", symbol: "camera", settings: false)
        } else if let frame = engine.frame {
            GeometryReader { geo in
                let frameSize = CGSize(width: frame.width, height: frame.height)
                ZStack {
                    Image(decorative: frame, scale: 1)
                        .resizable()
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                    if effect.needsFaces || selectedEffect.isForgeFace {
                        StoryFaceDecorations(faces: engine.faces, effect: effect, frameSize: frameSize, overlayGlyph: faceOverlayGlyph, overlayScale: 1)
                    }
                    if let focusMark {
                        StoryCameraFocusReticle(mark: focusMark, biasRange: engine.exposureBiasRange, motion: motion)
                            .id(focusMark.id)
                            .transition(.opacity)
                    }
                }
                .contentShape(Rectangle())
                // Tap to focus lives on the preview itself, under
                // the chrome in the ZStack, so every control above
                // it (close, flash, timer, flip, the rail, effects,
                // the rail, the shutter, the mode picker) wins
                // its own touches and a tap on a control can never
                // focus behind it. A tap is a still finger: the
                // travelling-finger swipe and the two-finger pinch
                // on the same preview keep their gestures, and a
                // double tap flips (the flip clears any mark the
                // first tap made).
                .gesture(SpatialTapGesture().onEnded { value in
                    focusCamera(at: value.location, previewSize: geo.size, frameSize: frameSize)
                })
                // The press and the sun drag ride along with
                // the tap: each decides by where the finger
                // landed, so a still finger can become the
                // long-press lock, a vertical slide off the
                // reticle becomes the exposure drag, and every
                // other finger keeps the meaning it already had.
                .simultaneousGesture(pressGesture(previewSize: geo.size, frameSize: frameSize))
                .simultaneousGesture(exposureDragGesture)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Camera preview")
                .accessibilityAddTraits(.isButton)
                .accessibilityHint("Double tap to focus in the centre")
                .accessibilityIdentifier("story.camera.preview")
                .accessibilityAction {
                    focusCamera(at: CGPoint(x: geo.size.width / 2, y: geo.size.height / 2),
                                previewSize: geo.size, frameSize: frameSize)
                }
                .accessibilityActions {
                    Button("Focus in the centre") {
                        focusCamera(at: CGPoint(x: geo.size.width / 2, y: geo.size.height / 2),
                                    previewSize: geo.size, frameSize: frameSize)
                    }
                    Button("Focus in the upper half") {
                        focusCamera(at: CGPoint(x: geo.size.width / 2, y: geo.size.height / 4),
                                    previewSize: geo.size, frameSize: frameSize)
                    }
                    Button("Focus in the lower half") {
                        focusCamera(at: CGPoint(x: geo.size.width / 2, y: geo.size.height * 3 / 4),
                                    previewSize: geo.size, frameSize: frameSize)
                    }
                }
                .onChange(of: geo.size, initial: true) { _, size in previewSize = size }
            }
        } else {
            VStack(spacing: 14) {
                ProgressView().tint(.white).controlSize(.large)
                Text("Starting camera…")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.85))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Starting camera")
        }
    }

    private func notice(_ title: String, message: String? = nil, symbol: String, settings: Bool) -> some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.title)
            Text(title).font(.headline).multilineTextAlignment(.center)
            if let message {
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.72))
                    .multilineTextAlignment(.center)
            }
            if settings {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
                .font(.subheadline.weight(.semibold))
                .frame(minHeight: StoryCameraLayout.minimumControl)
                .contentShape(Rectangle())
            }
        }
        .foregroundStyle(.white.opacity(0.9))
        .padding(.horizontal, 36)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Chrome

    private var chromePolicy: StoryCameraChrome {
        StoryCameraAvailability.chrome(mode: mode, denied: engine.denied,
                                       unavailable: engine.unavailable != nil,
                                       hasFrame: engine.frame != nil,
                                       usesAREffect: usesAREffect,
                                       allowedModes: allowedModes)
    }

    @ViewBuilder
    private var chrome: some View {
        if case .blocked(let nonCameraModes) = chromePolicy {
            VStack(spacing: 0) {
                HStack {
                    circle("xmark", label: "Close", id: "story.camera.close", action: onClose)
                    Spacer()
                }
                .padding(.horizontal, 14)
                .padding(.top, 6)
                Spacer(minLength: 0)
                blockedRoutes(nonCameraModes)
            }
        } else {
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
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .storyCameraGlass(in: Capsule(), interactive: false)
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
            if showsEffects, StoryCameraAvailability.offersFiltersAndEffects(mode: mode) { effectsTray.transition(motion.transition(.move(edge: .bottom).combined(with: .opacity))) }
            if mode == .video { speedRow.padding(.bottom, 6) }
            if mode == .ar { arStickerRow.padding(.bottom, 6) }
            if let hint = StoryCameraAvailability.faceHint(
                   effect: effect, faceCount: engine.faces.count,
                   forgeFaceTitle: faceOverlayGlyph == nil ? nil : selectedEffect.title),
               StoryCameraAvailability.offersFiltersAndEffects(mode: mode) {
                Label(hint, systemImage: "face.dashed")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .storyCameraGlass(in: Capsule(), interactive: false)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
                    .accessibilityIdentifier("story.camera.faceHint")
            }
            bottomControls
                .padding(.top, 20)
                .background(alignment: .bottom) { scrim(top: false) }
        }
        }
    }

    /// The routes that need no camera, offered while the camera is
    /// starting, refused or unavailable: the library always, plus
    /// Create and Layout where this stage allows them. No shutter
    /// and no capture mode appears here, so nothing pretends a
    /// frame exists.
    private func blockedRoutes(_ nonCameraModes: [StoryCaptureMode]) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { blockedRouteButtons(nonCameraModes) }
            VStack(spacing: 10) { blockedRouteButtons(nonCameraModes) }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 18)
    }

    @ViewBuilder
    private func blockedRouteButtons(_ nonCameraModes: [StoryCaptureMode]) -> some View {
        railItem("photo.on.rectangle.angled", "Library") { showsLibrary = true }
            .accessibilityIdentifier("story.create.library")
        if nonCameraModes.contains(.text) {
            railItem("textformat", "Create") { onText() }
        }
        if nonCameraModes.contains(.layout) {
            railItem("rectangle.split.2x2", "Layout") { onLayout() }
        }
    }

    /// A light falloff only: the glass itself carries the
    /// readability now, so the preview is not dimmed into a
    /// black stage at both ends.
    private func scrim(top: Bool) -> some View {
        LinearGradient(
            colors: top ? [.black.opacity(0.38), .clear] : [.clear, .black.opacity(0.44)],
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
                // The pinch's live readout; the stops below are
                // the same zoom without the gesture.
                Text(StoryCameraZoom.label(engine.zoom))
                    .font(.caption.monospacedDigit().weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12).frame(height: 32)
                    .storyCameraGlass(in: Capsule(), interactive: false)
            }
            Spacer()
            ModulaGlassGroup(spacing: 8) {
                HStack(spacing: 8) {
                    if mode != .ar, !usesAREffect {
                    circle(flashOn ? "bolt.fill" : "bolt.slash.fill", label: flashOn ? "Flash on" : "Flash off", id: "story.camera.flash", active: flashOn) {
                        flashOn.toggle()
                        HapticEngine.shared.play(.selection)
                    }
                    }
                    circle(timerSeconds == 0 ? "timer" : "\(timerSeconds).circle", label: timerSeconds == 0 ? "Timer off" : "Timer \(timerSeconds) seconds", id: "story.camera.timer", active: timerSeconds != 0) {
                        timerSeconds = timerSeconds == 0 ? 3 : (timerSeconds == 3 ? 10 : 0)
                        HapticEngine.shared.play(.selection)
                    }
                    .disabled(engine.isRecording || countdown != nil)
                    if mode != .ar, !usesAREffect {
                    circle("arrow.triangle.2.circlepath.camera", label: "Flip camera", id: "story.camera.flip") {
                        flipCamera()
                    }
                    .disabled(engine.isRecording || countdown != nil)
                    }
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
        // One glass capsule holding them, the chosen speed solid.
        HStack(spacing: 2) {
            ForEach(StoryClipSpeed.allCases) { item in
                let selected = speed == item
                Button {
                    speed = item
                    HapticEngine.shared.play(.selection)
                } label: {
                    Text(item.title)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(selected ? Color.black : Color.white)
                        .padding(.horizontal, 10)
                        .frame(minWidth: StoryCameraLayout.minimumControl, minHeight: StoryCameraLayout.minimumControl)
                        .background { if selected { Capsule().fill(.white).frame(height: 36) } }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clip speed \(item.title)")
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("story.camera.speed.\(item.title)")
            }
        }
        .padding(.horizontal, 5)
        .storyCameraGlass(in: Capsule(), interactive: false)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Clip speed")
        .disabled(engine.isRecording)
    }

    private var arStickerRow: some View {
        // One sticker tray: hint + emoji row + Clear in a single glass panel above the mode bar.
        VStack(alignment: .leading, spacing: 8) {
            Text(ar.lastTapMissed ? "No surface there yet — move slowly, then tap again" : ar.placed == 0 ? "Tap a surface to place a sticker" : "Move around — stickers stay put")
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
                                .background(Color.white.opacity(0.14), in: Circle())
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
                    .background(Color.white.opacity(0.16), in: Capsule())
                    .padding(.trailing, 14)
            }
        }
        }
        .padding(.vertical, 10)
        .storyCameraGlass(in: RoundedRectangle(cornerRadius: 26, style: .continuous), interactive: false)
        .padding(.horizontal, 10)
    }

    /// One Liquid Glass dock at the side, not a stack of flat
    /// pills: the routes out of the camera (Create, Layout), the
    /// effects tray where a photo really carries it, and Focus —
    /// the visible control for tap to focus, which centres the
    /// same real reticle a preview tap places. Zoom left this
    /// dock for its own stops above the shutter.
    @ViewBuilder
    private var leftRail: some View {
        let showsCreate = allowedModes?.contains(.text) ?? true
        let showsLayout = allowedModes?.contains(.layout) ?? true
        let showsEffectsItem = StoryCameraAvailability.offersFiltersAndEffects(mode: mode)
        let showsFocus = mode != .ar && !usesAREffect
        if showsCreate || showsLayout || showsEffectsItem || showsFocus {
            VStack(spacing: 2) {
                if showsCreate {
                    dockItem("textformat", "Create") { onText() }
                }
                if showsEffectsItem {
                    dockItem("face.smiling", "Effects", active: showsEffects || effect != .none) {
                        showsEffects.toggle()
                        if showsEffects { showsFilters = false }
                    }
                }
                if showsLayout {
                    dockItem("rectangle.split.2x2", "Layout") { onLayout() }
                }
                if showsFocus {
                    dockItem("viewfinder", "Focus") { focusCentre() }
                        .accessibilityIdentifier("story.camera.focus")
                }
            }
            .padding(6)
            .storyCameraGlass(in: RoundedRectangle(cornerRadius: 28, style: .continuous),
                              interactive: false)
        }
    }

    private func dockItem(_ symbol: String, _ title: String, active: Bool = false,
                          action: @escaping () -> Void) -> some View {
        Button {
            action()
            HapticEngine.shared.play(.selection)
        } label: {
            VStack(spacing: 3) {
                Image(systemName: symbol)
                    .font(.system(size: 18, weight: .semibold))
                Text(title)
                    .font(.caption2.weight(.semibold))
                    .fixedSize()
            }
            .foregroundStyle(active ? Color.black : Color.white)
            .padding(.horizontal, 6)
            .frame(minWidth: 62, minHeight: 54)
            .background {
                if active {
                    RoundedRectangle(cornerRadius: 22, style: .continuous).fill(.white)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(ModulaPressStyle(scale: 0.94, haptic: nil))
        .accessibilityLabel(title)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    /// The blocked camera's routes: the same glass, as labelled
    /// capsules somebody can reach without a preview behind them.
    private func railItem(_ symbol: String, _ title: String, active: Bool = false, action: @escaping () -> Void) -> some View {
        Button {
            action()
            HapticEngine.shared.play(.selection)
        } label: {
            HStack(spacing: 7) {
                Image(systemName: symbol)
                    .font(.system(size: 16, weight: .semibold))
                Text(title)
                    .font(.footnote.weight(.semibold))
                    .fixedSize()
            }
            .foregroundStyle(active ? Color.black : Color.white)
            .padding(.horizontal, 16)
            .frame(minHeight: 48)
            .storyCameraGlass(in: Capsule(), active: active)
            .contentShape(Capsule())
        }
        .buttonStyle(ModulaPressStyle(scale: 0.94, haptic: nil))
        .accessibilityLabel(title)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func circle(_ symbol: String, label: String, id: String, active: Bool = false,
                        action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(active ? Color.black : Color.white)
                .contentTransition(motion.symbolContentTransition)
                .frame(width: StoryCameraLayout.minimumControl, height: StoryCameraLayout.minimumControl)
                .storyCameraGlass(in: Circle(), active: active)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(active ? .isSelected : [])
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
                                    .background(Color.white.opacity(0.14), in: Circle())
                                    .overlay(Circle().strokeBorder(effect == item ? Color.white : .clear, lineWidth: 2.5))
                                Text(item.title)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                    .frame(width: 68)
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
                                .background(Color.white.opacity(0.14), in: Circle())
                            Text("Browse")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(width: 68)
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
                .background(Color.white.opacity(0.16), in: Capsule())
            }
        }
        .padding(.vertical, 12)
        .storyCameraGlass(in: RoundedRectangle(cornerRadius: 28, style: .continuous), interactive: false)
        .padding(.horizontal, 10)
        .padding(.bottom, 8)
    }

    private var bottomControls: some View {
        VStack(spacing: 8) {
            if showsFilters, StoryCameraAvailability.offersFiltersAndEffects(mode: mode) {
                filterTray
                    .transition(motion.transition(.move(edge: .bottom).combined(with: .opacity)))
            }
            if mode != .ar, !usesAREffect, engine.maxZoom > 1.05 {
                zoomStops
            }
            // The shutter owns the centre. Filters used to scroll
            // through its ring, which crowded it with coloured
            // circles and pushed it off centre; they now live in
            // their own labelled tray behind one clear button.
            ZStack {
                shutter
                HStack(alignment: .center) {
                    if mode == .video, !clips.isEmpty {
                        Button { undoClip() } label: {
                            Image(systemName: "arrow.uturn.backward")
                                .font(.system(size: 17, weight: .semibold)).foregroundStyle(.white)
                                .frame(width: 48, height: 48)
                                .storyCameraGlass(in: Circle())
                        }
                        .buttonStyle(.plain)
                        .disabled(engine.isRecording || merging)
                        .accessibilityLabel("Undo last clip")
                    } else {
                        Button {
                            showsLibrary = true
                            HapticEngine.shared.play(.selection)
                        } label: {
                            VStack(spacing: 3) {
                                Image(systemName: "photo.on.rectangle.angled")
                                    .font(.system(size: 18, weight: .semibold))
                                Text("Library").font(.caption2.weight(.semibold))
                            }
                            .foregroundStyle(.white)
                            .frame(width: 66, height: 58)
                            .storyCameraGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Photo library")
                        .accessibilityIdentifier("story.create.library")
                    }
                    Spacer(minLength: 0)
                    if mode == .video, !clips.isEmpty {
                        Button { finishClips() } label: {
                            Image(systemName: "checkmark")
                                .font(.system(size: 17, weight: .bold))
                                .frame(width: 48, height: 48)
                                .modulaPrimaryCTA(in: Circle())
                        }
                        .buttonStyle(.plain)
                        .disabled(engine.isRecording || merging)
                        .accessibilityLabel(clips.count == 1 ? "Done, use 1 clip" : "Done, use \(clips.count) clips")
                    } else if StoryCameraAvailability.offersFiltersAndEffects(mode: mode) {
                        Button {
                            showsFilters.toggle()
                            if showsFilters { showsEffects = false }
                            HapticEngine.shared.play(.selection)
                        } label: {
                            VStack(spacing: 3) {
                                Image(systemName: "camera.filters")
                                    .font(.system(size: 18, weight: .semibold))
                                Text("Filters").font(.caption2.weight(.semibold))
                            }
                            .foregroundStyle(showsFilters ? Color.black : Color.white)
                            .frame(width: 66, height: 58)
                            .storyCameraGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous),
                                              active: showsFilters)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Filters")
                        .accessibilityAddTraits(showsFilters ? .isSelected : [])
                        .accessibilityIdentifier("story.camera.filters")
                    } else {
                        Color.clear.frame(width: 66, height: 58)
                    }
                }
            }
            .frame(height: 94)
            .padding(.horizontal, 16)

            // A stage with one capture mode has no choice to
            // dress up as a bar.
            if captureModes.count > 1 {
                modePicker
                    .padding(.horizontal, 10)
                    .padding(.bottom, 8)
            } else {
                Color.clear.frame(height: 8)
            }
        }
    }

    /// The lens stops above the shutter, in one glass capsule:
    /// the pinch's visible alternative, drawn from the live
    /// device's ceiling so a stop this lens does not have is
    /// never offered. The stop the zoom is resting on is solid;
    /// between stops the readout at the top names the value.
    private var zoomStops: some View {
        HStack(spacing: 2) {
            ForEach(StoryCameraZoom.stops(maxZoom: engine.maxZoom), id: \.self) { stop in
                let selected = StoryCameraZoom.isSelected(stop: stop, zoom: engine.zoom)
                Button {
                    engine.setZoom(stop)
                    HapticEngine.shared.play(.selection)
                } label: {
                    Text(StoryCameraZoom.label(stop))
                        .font(.footnote.monospacedDigit().weight(.bold))
                        .foregroundStyle(selected ? Color.black : Color.white)
                        .frame(minWidth: StoryCameraLayout.minimumControl,
                               minHeight: StoryCameraLayout.minimumControl)
                        .background { if selected { Circle().fill(.white).frame(width: 36, height: 36) } }
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Zoom \(StoryCameraZoom.label(stop))")
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("story.camera.zoom.\(StoryCameraZoom.label(stop))")
            }
        }
        .padding(.horizontal, 5)
        .storyCameraGlass(in: Capsule(), interactive: false)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Zoom")
    }

    /// The mode rail: every capture mode's label in one row
    /// inside the glass, sliding under a fixed centre highlight
    /// in Apple's pattern. The selected mode rests centred on
    /// the highlight; a drag carries the whole row with the
    /// finger (resisted past either end), the labels fade where
    /// the glass ends so the slide is discoverable, and on
    /// release the row snaps to whichever label the drag left
    /// nearest the centre — a flick carries further than the
    /// finger travelled. Tapping a label still selects it
    /// directly, so the drag is never the only way to move, and
    /// VoiceOver keeps the buttons. A real drag past a tap's
    /// wobble wins over the buttons underneath; a still finger
    /// still taps.
    private var modePicker: some View {
        GeometryReader { geo in
            let viewport = geo.size.width
            let modes = captureModes
            let selectedIndex = modes.firstIndex(of: mode) ?? 0
            let offset = StoryCameraModeRail.restingOffset(selectedIndex: selectedIndex, viewportWidth: viewport)
                + railDragOffset
            let highlighted = StoryCameraModeRail.highlightedIndex(
                offset: offset, count: modes.count, viewportWidth: viewport)
            // Top-leading, not centred: the rail's maths place
            // the row's leading edge, so the row must start at
            // the bar's own leading edge for the offsets to
            // mean what StoryCameraModeRail says they mean.
            // The highlight is then centred explicitly.
            ZStack(alignment: .topLeading) {
                Capsule()
                    .fill(.white)
                    .frame(width: StoryCameraModeRail.slotWidth - 12, height: 50)
                    .position(x: viewport / 2, y: 30)
                HStack(spacing: 0) {
                    ForEach(modes, id: \.self) { item in
                        let on = modes.indices.contains(highlighted) && modes[highlighted] == item
                        Button { select(item) } label: {
                            VStack(spacing: 2) {
                                Image(systemName: item.systemImage)
                                    .font(.system(size: 13, weight: .bold))
                                Text(item.rawValue.uppercased())
                                    .font(.system(size: 11, weight: on ? .bold : .semibold))
                                    .kerning(0.5)
                                    .fixedSize()
                            }
                            .foregroundStyle(on ? Color.black : Color.white.opacity(0.88))
                            .frame(width: StoryCameraModeRail.slotWidth, height: 50)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(item.rawValue)
                        .accessibilityAddTraits(item == mode ? .isSelected : [])
                        .accessibilityIdentifier("story.camera.mode.\(item.rawValue)")
                    }
                }
                .offset(x: offset, y: 5)
            }
            .frame(width: viewport, height: 60)
            // The fade lives on the bar, not the row: the
            // labels dissolve where the glass ends, whichever
            // of them is passing, while the highlight at the
            // centre — where the gradient is fully opaque —
            // and the glass behind (a background, added after
            // the mask) stay solid.
            .mask {
                LinearGradient(gradient: Gradient(stops: StoryCameraModeRail.fadesEdges(count: modes.count, viewportWidth: viewport)
                    ? [Gradient.Stop(color: .clear, location: 0),
                       Gradient.Stop(color: .black, location: 0.13),
                       Gradient.Stop(color: .black, location: 0.87),
                       Gradient.Stop(color: .clear, location: 1)]
                    : [Gradient.Stop(color: .black, location: 0),
                       Gradient.Stop(color: .black, location: 1)]),
                    startPoint: .leading, endPoint: .trailing)
            }
            .clipShape(Capsule())
            .storyCameraGlass(in: Capsule(), interactive: false)
            .contentShape(Capsule())
            .highPriorityGesture(railDragGesture)
        }
        .frame(height: 60)
        .animation(motion.animation(.spring(response: 0.34, dampingFraction: 0.84)), value: mode)
        .disabled(modeLocked)
        .opacity(modeLocked ? 0.55 : 1)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Capture mode")
    }

    private var railDragGesture: some Gesture {
        DragGesture(minimumDistance: 10)
            .onChanged { value in
                guard !modeLocked,
                      abs(value.translation.width) > abs(value.translation.height) else { return }
                railDragOffset = StoryCameraModeRail.dragOffset(
                    translation: value.translation.width,
                    selectedIndex: captureModes.firstIndex(of: mode) ?? 0,
                    count: captureModes.count)
            }
            .onEnded { value in
                let modes = captureModes
                let selectedIndex = modes.firstIndex(of: mode) ?? 0
                defer {
                    withAnimation(motion.animation(.spring(response: 0.34, dampingFraction: 0.84))) {
                        railDragOffset = 0
                    }
                }
                guard !modeLocked,
                      abs(value.translation.width) > abs(value.translation.height) else { return }
                let target = StoryCameraModeRail.targetIndex(
                    translation: value.translation.width,
                    predicted: value.predictedEndTranslation.width,
                    selectedIndex: selectedIndex, count: modes.count)
                guard modes.indices.contains(target), modes[target] != mode else { return }
                select(modes[target])
            }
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

    /// Labelled filters in their own tray. Every look here is a
    /// real Core Image chain in the frame pipeline, so the photo
    /// carries exactly what the preview showed.
    private var filterTray: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(StoryFilter.catalog) { item in
                    Button { selectFilter(item.id) } label: {
                        VStack(spacing: 4) {
                            Circle()
                                .fill(filterTint(item.id))
                                .overlay {
                                    Image(systemName: item.systemImage)
                                        .font(.system(size: 17, weight: .semibold))
                                        .foregroundStyle(.white)
                                }
                                .frame(width: 50, height: 50)
                                .overlay(Circle().strokeBorder(.white.opacity(filterID == item.id ? 1 : 0.35), lineWidth: filterID == item.id ? 2.5 : 1))
                            Text(item.title)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                                .frame(width: 68)
                        }
                    }
                    .buttonStyle(ModulaPressStyle(scale: 0.92, haptic: nil))
                    .accessibilityLabel("\(item.title) filter")
                    .accessibilityAddTraits(filterID == item.id ? .isSelected : [])
                }
            }
            .padding(.horizontal, 14)
        }
        .modulaHorizontalRail()
        .padding(.vertical, 12)
        .storyCameraGlass(in: RoundedRectangle(cornerRadius: 28, style: .continuous), interactive: false)
        .padding(.horizontal, 10)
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

    /// The shutter: a Liquid Glass halo, a white ring, and a
    /// solid disc that says what it will do — white for a photo
    /// (AR carries its glyph, never a red record disc for a
    /// snapshot), red for a recording, the Boomerang and
    /// Hands-free glyphs in the disc, a rounded square and the
    /// progress ring while recording.
    private var shutter: some View {
        let recording = engine.isRecording
        let still = mode == .photo || mode == .ar
        return ZStack {
            Color.clear
                .frame(width: 92, height: 92)
                .storyCameraGlass(in: Circle(), interactive: false)
            Circle().strokeBorder(.white, lineWidth: 4.5).frame(width: 82, height: 82)
            if recording {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(.red)
                    .frame(width: 32, height: 32)
                Circle().trim(from: 0, to: min(engine.recordedSeconds / recordLimit, 1))
                    .stroke(.red, style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: 82, height: 82)
            } else {
                ZStack {
                    Circle()
                        .fill(still ? Color.white : Color.red)
                        .frame(width: 68, height: 68)
                        .shadow(color: .black.opacity(0.22), radius: 6, y: 2)
                    if mode == .ar || mode == .boomerang || mode == .handsFree {
                        Image(systemName: mode.systemImage)
                            .font(.system(size: 22, weight: .bold))
                            .foregroundStyle(still ? Color.black : Color.white)
                    }
                }
                .scaleEffect(pressing && !motion.isReduced ? 0.9 : 1)
            }
        }
        .animation(motion.animation(.spring(response: 0.28, dampingFraction: 0.7)), value: pressing)
        .animation(motion.animation(.snappy(duration: 0.2)), value: mode)
        .contentShape(Circle())
        .gesture(shutterGesture)
        .accessibilityElement()
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel(recording ? "Stop recording" : (mode == .photo ? (canVideo ? "Take photo, hold to record" : "Take photo") : mode == .ar ? "Take AR photo" : "Record \(mode.rawValue)"))
        .accessibilityAction { tapShutter() }
        .accessibilityActions {
            if StoryCameraRecordAction.isAvailable(mode: mode, canVideo: canVideo, isRecording: recording, isReady: engine.isReady, countingDown: countdown != nil) {
                Button("Record video") { startAccessibilityRecording() }
            }
        }
        .accessibilityIdentifier("story.camera.shutter")
        .disabled(!StoryCameraAvailability.captureReady(mode: mode, isReady: engine.isReady, hasFrame: engine.frame != nil, usesAREffect: usesAREffect))
        .opacity(StoryCameraAvailability.captureReady(mode: mode, isReady: engine.isReady, hasFrame: engine.frame != nil, usesAREffect: usesAREffect) ? 1 : 0.45)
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

    // MARK: Tap to focus

    /// One tap, converted through the aspect-fill crop, the
    /// connection rotation and the front mirror, then applied to
    /// the real device. The aiming reticle is on the spot the
    /// moment the finger lands; it firms up only once the device
    /// has accepted the point, and a camera with no point of
    /// interest removes it and says so plainly instead of leaving
    /// a dummy standing. Works while recording and during the
    /// countdown. The two companions this design pairs with the
    /// tap — the sun drag and the long-press lock — are built so
    /// they cannot fight the gestures that were already here:
    /// the drag is claimed only by a vertical slide that begins
    /// on the reticle's own patch (the swipe policy is told to
    /// leave those alone), and the lock is a finger held still,
    /// which no swipe or pinch ever is.
    private func focusCamera(at point: CGPoint, previewSize: CGSize, frameSize: CGSize) {
        guard engine.isReady, !merging else { return }
        // The release of the very press that locked can land as
        // a tap on the same spot: that is the lock's own finger
        // leaving, not a request to focus again and unlock.
        if let lockedAt = focusLockedAt, Date().timeIntervalSince(lockedAt) < 1,
           let mark = focusMark, mark.isLocked,
           hypot(point.x - mark.point.x, point.y - mark.point.y) < 30 { return }
        let position = engine.position
        guard let devicePoint = StoryCameraFocusPoint.devicePoint(
            tap: point, previewSize: previewSize, frameSize: frameSize, position: position
        ) else { return }
        focusDevicePoint = devicePoint
        focusLockedAt = nil
        // The intent shows at once. Applying a point on the
        // device also ends any lock and centres the bias, so a
        // fresh tap is always the way back to the camera's own
        // judgement.
        let mark = StoryCameraFocusMark(id: UUID(), point: point)
        withAnimation(motion.animation(.easeOut(duration: 0.12))) {
            focusMark = mark
            focusNotice = nil
        }
        focusTask?.cancel()
        focusTask = Task { @MainActor in
            let outcome = await engine.focus(at: devicePoint, position: position)
            // A newer tap, a flip or a mode change owns the mark
            // now; this answer is stale whatever it says.
            guard !Task.isCancelled, engine.position == position, focusMark?.id == mark.id else { return }
            switch outcome {
            case .applied(let focused, _):
                focusMark?.confirmed = true
                focusMark?.focused = focused
                HapticEngine.shared.play(.selection)
                AccessibilityNotification.Announcement(focused ? "Focused" : "Exposure set").post()
                scheduleFocusDismissal()
            case .unsupported:
                showFocusNotice("This camera can’t focus on a tap")
            case .unavailable:
                showFocusNotice("Couldn’t focus there")
            }
        }
    }

    /// A confirmed, unlocked mark rests for a beat and fades.
    /// A locked mark, and a mark whose sun is being dragged,
    /// are never dismissed from under the person using them:
    /// the task checks both when it wakes.
    private func scheduleFocusDismissal() {
        guard let mark = focusMark, mark.confirmed, !mark.isLocked else { return }
        focusTask?.cancel()
        focusTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1250))
            guard !Task.isCancelled, focusMark?.id == mark.id,
                  focusMark?.isLocked == false, exposureDragStartBias == nil else { return }
            withAnimation(motion.animation(.easeIn(duration: 0.3))) { focusMark = nil }
        }
    }

    /// The long press: lock focus and exposure where the finger
    /// rests. The mark goes aiming at once, as a tap's does, and
    /// the LOCKED label appears only for the halves the device
    /// really locked — a fixed-focus front camera can hold its
    /// exposure and says exactly that. The lock then holds until
    /// a tap moves focus somewhere else, the sun drag takes the
    /// exposure half back, or the mark is cleared by a flip or a
    /// mode change, which returns the device to the centre
    /// rather than leaving it locked with nothing on screen.
    private func lockCamera(at point: CGPoint, previewSize: CGSize, frameSize: CGSize) {
        guard engine.isReady, !merging else { return }
        let position = engine.position
        guard let devicePoint = StoryCameraFocusPoint.devicePoint(
            tap: point, previewSize: previewSize, frameSize: frameSize, position: position
        ) else { return }
        focusDevicePoint = devicePoint
        let markID: UUID
        if let existing = focusMark,
           hypot(point.x - existing.point.x, point.y - existing.point.y) < 30 {
            // The press grew out of the tap that placed this
            // mark: same reticle, now to be held.
            markID = existing.id
        } else {
            markID = UUID()
            withAnimation(motion.animation(.easeOut(duration: 0.12))) {
                focusMark = StoryCameraFocusMark(id: markID, point: point)
                focusNotice = nil
            }
        }
        focusTask?.cancel()
        lockApplyTask?.cancel()
        lockApplyTask = Task { @MainActor in
            let outcome = await engine.lockFocus(at: devicePoint, position: position)
            guard !Task.isCancelled, engine.position == position, focusMark?.id == markID else { return }
            switch outcome {
            case .locked(let focusLocked, let exposureLocked):
                guard var mark = focusMark else { return }
                mark.confirmed = true
                mark.focused = focusLocked || mark.focused
                mark.lockedFocus = focusLocked
                mark.lockedExposure = exposureLocked
                mark.bias = 0
                focusMark = mark
                focusLockedAt = Date()
                HapticEngine.shared.play(.lightImpact)
                let announcement = focusLocked && exposureLocked ? "Focus and exposure locked"
                    : focusLocked ? "Focus locked" : "Exposure locked"
                AccessibilityNotification.Announcement(announcement).post()
            case .unsupported:
                showFocusNotice("This camera can’t lock focus or exposure")
            case .unavailable:
                showFocusNotice("Couldn’t lock there")
            }
        }
    }

    /// The long press itself. A DragGesture with no minimum
    /// distance is the only press that reports where it landed;
    /// it decides nothing on its own — a still finger starts a
    /// half-second timer, any travel past a tap's wobble cancels
    /// it, and the tap, the swipes and the pinch keep their own
    /// meanings exactly as before.
    private func pressGesture(previewSize: CGSize, frameSize: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .local)
            .onChanged { value in
                if pressStartPoint == nil {
                    pressStartPoint = value.startLocation
                    pressStill = true
                    let start = value.startLocation
                    focusLockTask?.cancel()
                    focusLockTask = Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(500))
                        guard !Task.isCancelled, pressStill, pressStartPoint == start,
                              pinchBase == nil else { return }
                        lockCamera(at: start, previewSize: previewSize, frameSize: frameSize)
                    }
                } else if pressStill,
                          hypot(value.location.x - value.startLocation.x,
                                value.location.y - value.startLocation.y) > 12 {
                    pressStill = false
                    focusLockTask?.cancel()
                }
            }
            .onEnded { _ in
                pressStartPoint = nil
                pressStill = false
                focusLockTask?.cancel()
            }
    }

    /// The sun drag: a vertical slide that begins on the
    /// reticle's patch dials the exposure bias in on the real
    /// device, the sun riding the reticle as it goes. It claims
    /// nothing else — the same slide begun anywhere else is the
    /// trays' swipe, and the swipe policy leaves reticle-born
    /// vertical drags to this. Taking the slide while the
    /// exposure is locked hands that half back to the device
    /// first: a locked exposure cannot be biased, and the
    /// label updates to say only the focus remains held.
    private var exposureDragGesture: some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .local)
            .onChanged { value in
                guard let mark = focusMark, mark.confirmed,
                      StoryCameraExposureDrag.claims(start: value.startLocation, reticle: mark.point),
                      abs(value.translation.height) > abs(value.translation.width)
                else { return }
                if exposureDragStartBias == nil {
                    exposureDragStartBias = mark.bias
                    if mark.lockedExposure, let devicePoint = focusDevicePoint {
                        engine.unlockExposure(at: devicePoint, position: engine.position)
                        focusMark?.lockedExposure = false
                    }
                    // The mark stays while it is being worked.
                    focusTask?.cancel()
                }
                let bias = StoryCameraExposureDrag.bias(
                    start: exposureDragStartBias ?? 0,
                    translationY: value.translation.height,
                    range: engine.exposureBiasRange)
                if bias != focusMark?.bias {
                    focusMark?.bias = bias
                    engine.setExposureBias(bias, position: engine.position)
                }
            }
            .onEnded { _ in
                guard exposureDragStartBias != nil else { return }
                exposureDragStartBias = nil
                scheduleFocusDismissal()
            }
    }

    private func showFocusNotice(_ message: String) {
        withAnimation(motion.animation(.easeOut(duration: 0.12))) {
            focusMark = nil
            focusNotice = message
        }
        AccessibilityNotification.Announcement(message).post()
        focusTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, focusNotice == message else { return }
            withAnimation(motion.animation(.easeIn(duration: 0.3))) { focusNotice = nil }
        }
    }

    private func clearFocusMark() {
        let wasLocked = focusMark?.isLocked == true
        focusTask?.cancel()
        focusTask = nil
        lockApplyTask?.cancel()
        lockApplyTask = nil
        focusLockTask?.cancel()
        focusLockTask = nil
        pressStartPoint = nil
        pressStill = false
        exposureDragStartBias = nil
        focusMark = nil
        focusNotice = nil
        focusLockedAt = nil
        focusDevicePoint = nil
        if wasLocked {
            // Nothing on screen may outlive its lock: the
            // device goes back to metering the centre,
            // continuously, as a restarted session begins.
            engine.unlockToCentre(position: engine.position)
        }
    }

    /// The dock's Focus control: the same real focus a preview
    /// tap places, in the centre, for anybody who would rather
    /// press a labelled button than discover the tap.
    private func focusCentre() {
        guard let frame = engine.frame, previewSize != .zero else { return }
        focusCamera(at: CGPoint(x: previewSize.width / 2, y: previewSize.height / 2),
                    previewSize: previewSize,
                    frameSize: CGSize(width: frame.width, height: frame.height))
    }

    /// The flip button and the preview's double tap, one guard:
    /// never while recording, never under a countdown that is
    /// about to fire into a restarting session, and never in the
    /// AR sessions, which own their own camera.
    private func flipCamera() {
        guard mode != .ar, !usesAREffect, !engine.isRecording, countdown == nil else { return }
        engine.flip()
        HapticEngine.shared.play(.selection)
    }

    // MARK: Gestures

    /// Pinch to zoom, on the device, so the recording carries it
    /// too. The stops above the shutter are the same zoom without
    /// the gesture. A pinch also holds the swipe off for a beat
    /// after the fingers lift: the travelling finger of a pinch
    /// used to be able to land as a filter swipe on the way out.
    private var pinchGesture: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                if pinchBase == nil { pinchBase = engine.zoom }
                swipeSuppressedUntil = Date().addingTimeInterval(0.4)
                engine.setZoom((pinchBase ?? 1) * value.magnification)
            }
            .onEnded { _ in
                pinchBase = nil
                swipeSuppressedUntil = Date().addingTimeInterval(0.4)
            }
    }

    /// One travelling finger across the preview, decided by
    /// StoryCameraSwipePolicy: filters in Photo, modes in the
    /// recording modes, trays on a vertical swipe — each with its
    /// visible control still on screen, and none of them while
    /// recording.
    private var previewSwipeGesture: some Gesture {
        DragGesture(minimumDistance: 32)
            .onEnded { value in
                // A vertical slide that began on the reticle is
                // the sun drag, never the trays: the exposure
                // gesture has been metering it all along.
                if let mark = focusMark, mark.confirmed,
                   abs(value.translation.height) > abs(value.translation.width),
                   StoryCameraExposureDrag.claims(start: value.startLocation, reticle: mark.point) { return }
                guard let action = StoryCameraSwipePolicy.action(
                    translation: value.translation, mode: mode,
                    isRecording: engine.isRecording, modeLocked: modeLocked,
                    pinching: Date() < swipeSuppressedUntil) else { return }
                switch action {
                case .filter(let step):
                    stepFilter(by: step)
                case .mode(let step):
                    if let next = StoryCameraModeCarousel.stepped(captureModes, from: mode, by: step) {
                        select(next)
                    }
                case .showFilters:
                    withAnimation(motion.animation(.snappy(duration: 0.22))) {
                        showsFilters = true
                        showsEffects = false
                    }
                    HapticEngine.shared.play(.selection)
                case .hideTrays:
                    guard showsFilters || showsEffects else { return }
                    withAnimation(motion.animation(.snappy(duration: 0.22))) {
                        showsFilters = false
                        showsEffects = false
                    }
                    HapticEngine.shared.play(.selection)
                }
            }
    }

    /// A filter swipe lands on a named look or on nothing: at
    /// either end of the catalogue it simply stays, and the name
    /// of the new look is shown over the preview it changed.
    private func stepFilter(by step: Int) {
        let ids = StoryFilter.catalog.map(\.id)
        guard let id = StoryCameraSwipePolicy.steppedID(ids, from: filterID ?? "none", by: step)
        else { return }
        selectFilter(id)
        guard let title = StoryFilter.catalog.first(where: { $0.id == id })?.title else { return }
        filterNoticeTask?.cancel()
        withAnimation(motion.animation(.easeOut(duration: 0.12))) { filterNotice = title }
        AccessibilityNotification.Announcement("\(title) filter").post()
        filterNoticeTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1100))
            guard !Task.isCancelled, filterNotice == title else { return }
            withAnimation(motion.animation(.easeIn(duration: 0.3))) { filterNotice = nil }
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
