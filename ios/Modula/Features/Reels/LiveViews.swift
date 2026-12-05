import AVFoundation
import SwiftUI

// MARK: - Live v1 (real broadcaster + viewer)
//
// The dev-preview local data is gone. `LiveHostFlow` now opens the real
// broadcaster (camera -> LiveKit Swift SDK, `LiveBroadcasterView`) and
// `LiveViewerView` is the real subscriber. Everything still sits behind the
// `dev.live` flag — keep it until the server API lands and the capability
// endpoint reports `live.enabled` (DESIGN.md §3). The flag gates the entries
// in Command Center and the Reels create menu; the capability check itself
// lives in LiveRepository.capabilities().
//
// The server API is built in parallel (branch server/p1-live-streaming).
// Until it lands, going live fails at stream creation with a plain message
// ("Live isn't available yet") and nothing is broadcast.

enum LiveFeatureFlags {
    static let key = "dev.live"
    /// On by default in DEBUG builds (dev preview), off by default in release.
    static var isEnabled: Bool {
        #if DEBUG
        (UserDefaults.standard.object(forKey: key) as? Bool) ?? true
        #else
        UserDefaults.standard.bool(forKey: key)
        #endif
    }
}

// MARK: Entry flow

/// Entry point from Command Center and the Reels create menu. Presents the
/// real broadcaster; the viewer lives behind `LiveNowView`.
struct LiveHostFlow: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        LiveBroadcasterView(client: app.client) { dismiss() }
    }
}

/// Real session stats, from this device's live only.
struct LiveSessionStats: Equatable {
    var startedAt: Date?
    var duration: TimeInterval = 0
    var hearts = 0
    var comments = 0
    var peakViewers = 0
}

// MARK: Summary

struct LiveSummaryView: View {
    let title: String
    let stats: LiveSessionStats
    var onDone: () -> Void

    var body: some View {
        VStack(spacing: 20) {
            Spacer()
            Image(systemName: "checkmark.circle.fill").font(.system(size: 56)).foregroundStyle(.green)
            Text("Live ended").font(.title.bold()).foregroundStyle(.white)
            if !title.isEmpty { Text(title).foregroundStyle(.white.opacity(0.7)) }
            HStack(spacing: ModulaSpacing.sm) {
                stat("Duration", Duration.seconds(stats.duration).formatted(.time(pattern: .minuteSecond)))
                stat("Hearts", "\(stats.hearts)")
                stat("Comments", "\(stats.comments)")
                if stats.peakViewers > 0 { stat("Peak viewers", "\(stats.peakViewers)") }
            }
            Text("Viewer counts are approximate.")
                .font(.caption).foregroundStyle(.white.opacity(0.6))
            Spacer()
            Button(action: onDone) {
                Text("Done").font(.headline).foregroundStyle(.white)
                    .frame(maxWidth: .infinity).frame(height: 52)
                    .modulaGlass(in: Capsule(), tint: .white.opacity(0.2), specular: true)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, ModulaSpacing.lg)
            .accessibilityIdentifier("live.summary.done")
        }
        .padding(.bottom, 20)
        .accessibilityIdentifier("live.summary")
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(spacing: ModulaSpacing.xxs) {
            Text(value).font(.title2.bold()).monospacedDigit().foregroundStyle(.white)
            Text(label).font(.caption).foregroundStyle(.white.opacity(0.7))
        }
        .frame(maxWidth: .infinity).padding(.vertical, 14)
        .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.card, style: .continuous), interactive: false)
    }
}

// MARK: Floating hearts (shared by host + viewer)

struct FloatingHeart: Identifiable, Equatable {
    let id = UUID()
    var xJitter: CGFloat
}

struct FloatingHeartView: View {
    let heart: FloatingHeart
    var reduceMotion: Bool
    @State private var rise = false

    var body: some View {
        Image(systemName: "heart.fill")
            .font(.system(size: 28))
            .foregroundStyle(.pink)
            .shadow(color: .pink.opacity(0.5), radius: 6)
            .offset(x: heart.xJitter + (rise && !reduceMotion ? CGFloat.random(in: -20...20) : 0), y: rise ? (reduceMotion ? -40 : -260) : 0)
            .opacity(rise ? 0 : 1)
            .scaleEffect(rise ? 1.2 : 0.6)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            .padding(.trailing, 34)
            .padding(.bottom, 120)
            .onAppear { withAnimation(.easeOut(duration: reduceMotion ? 0.6 : 1.8)) { rise = true } }
    }
}

// MARK: Camera (setup preview only — the live picture comes from LiveKit)

/// AVCaptureSession start/stop are thread-safe and blocking; run them off the main actor.
private struct LiveSessionBox: @unchecked Sendable {
    let session: AVCaptureSession
    func start() { if !session.isRunning { session.startRunning() } }
    func stop() { if session.isRunning { session.stopRunning() } }
}

@MainActor @Observable
final class LiveCameraModel {
    let session = AVCaptureSession()
    private(set) var authorized = true
    private var position: AVCaptureDevice.Position = .front

    func start() async {
        var granted = AVCaptureDevice.authorizationStatus(for: .video) == .authorized
        if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
            granted = await AVCaptureDevice.requestAccess(for: .video)
        }
        authorized = granted
        guard granted else { return }
        configure()
        let box = LiveSessionBox(session: session)
        Task.detached { box.start() }
    }

    func stop() {
        let box = LiveSessionBox(session: session)
        Task.detached { box.stop() }
    }

    func flip() {
        position = position == .front ? .back : .front
        configure()
    }

    private func configure() {
        session.beginConfiguration()
        session.inputs.forEach { session.removeInput($0) }
        if let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position),
           let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) {
            session.addInput(input)
        }
        session.commitConfiguration()
    }
}

struct LiveCameraPreview: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspectFill
        view.backgroundColor = .black
        return view
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {}

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }
}

enum LiveLook: String, CaseIterable, Identifiable {
    case natural, warm, cool, vivid
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var tint: Color? {
        switch self {
        case .natural: nil
        case .warm: Color.orange.opacity(0.35)
        case .cool: Color.blue.opacity(0.3)
        case .vivid: Color.pink.opacity(0.25)
        }
    }
}
