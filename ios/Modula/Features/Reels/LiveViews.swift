import AVFoundation
import SwiftUI

// MARK: - Live v1 (real broadcaster + viewer)
//
// The dev-preview local data is gone. `LiveHostFlow` now opens the real
// broadcaster (camera -> LiveKit Swift SDK, `LiveBroadcasterView`) and
// `LiveViewerView` is the real subscriber. Discovery (`LiveNowView`) is
// gated on the server capability endpoint — it hides Live with a plain
// message when `live.enabled` is false. The host entry points (Command
// Center, Reels create menu) follow the same probe through
// `LiveBroadcastGate`: the Go Live affordance appears exactly when the
// probe reports Live enabled, and `LiveHostFlow` re-checks the probe
// before opening the broadcaster, showing the honest unavailable state
// when the server reports Live off.

/// Broadcast-side gate driven by the server capability probe
/// (GET /v1/live/capabilities). This replaces the old local dev.live
/// UserDefaults flag (on in DEBUG, off in release): the broadcast entry
/// points now follow the server, so enabling Live server-side enables
/// broadcasting in the app with no app update, and a disabled probe
/// keeps the honest off state.
@MainActor @Observable
final class LiveBroadcastGate {
    enum State: Equatable {
        /// Probe not answered yet — entry points stay hidden rather than
        /// showing broadcast UI the server may not allow.
        case unknown
        case available(LiveCapabilities)
        case unavailable
        /// The probe itself failed (offline, 5xx, account changed):
        /// retryable, and never dressed as unavailable.
        case failed(String)
    }

    private(set) var state: State = .unknown
    private let repository: LiveRepository

    init(client: GreenfieldClient) {
        repository = LiveRepository(client: client)
    }

    /// The probed capabilities when the server reports Live enabled.
    var capabilities: LiveCapabilities? {
        if case .available(let capabilities) = state { return capabilities }
        return nil
    }

    var canBroadcast: Bool { capabilities != nil }

    func load() async {
        do {
            let capabilities = try await repository.capabilities()
            state = capabilities.enabled ? .available(capabilities) : .unavailable
        } catch {
            state = .failed((error as? LiveError)?.userFacingMessage
                ?? "Live couldn't be checked right now.")
        }
    }
}

// MARK: Entry flow

/// Entry point from Command Center and the Reels create menu. Re-checks
/// the server capability probe before presenting the broadcaster: enabled
/// opens the real broadcaster with the probed capabilities, disabled
/// shows the honest unavailable state. The viewer lives behind
/// `LiveNowView`.
struct LiveHostFlow: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var gate: LiveBroadcastGate?

    var body: some View {
        Group {
            if let capabilities = gate?.capabilities {
                LiveBroadcasterView(client: app.client, capabilities: capabilities) { dismiss() }
            } else if gate?.state == .unavailable {
                LiveUnavailableView { dismiss() }
            } else if case .failed(let message) = gate?.state {
                ZStack {
                    Color.black.ignoresSafeArea()
                    ContentUnavailableView {
                        Label("Live couldn't be checked", systemImage: "dot.radiowaves.left.and.right")
                    } description: {
                        Text(message)
                    } actions: {
                        Button("Try again") { Task { await gate?.load() } }
                        Button("Done") { dismiss() }
                    }
                    .foregroundStyle(.white)
                }
                .environment(\.colorScheme, .dark)
            } else {
                ZStack {
                    Color.black.ignoresSafeArea()
                    ProgressView("Checking live availability\u{2026}")
                        .tint(.white)
                        .foregroundStyle(.white)
                }
                .environment(\.colorScheme, .dark)
            }
        }
        .task {
            if gate == nil {
                let created = LiveBroadcastGate(client: app.client)
                gate = created
                await created.load()
            }
        }
    }
}

/// Honest off state for the host flow: the capability probe reported
/// Live disabled, so there is no broadcast UI to show — the same copy
/// the viewer side (LiveNowView) uses for the disabled probe.
private struct LiveUnavailableView: View {
    var onDone: () -> Void

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            ContentUnavailableView {
                Label("Live isn't available yet", systemImage: "dot.radiowaves.left.and.right")
            } description: {
                Text("The streaming service is still being set up.")
            } actions: {
                Button("Done", action: onDone)
            }
            .foregroundStyle(.white)
        }
        .environment(\.colorScheme, .dark)
        .accessibilityIdentifier("live.unavailable")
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
    /// Precomputed at creation, never random in body.
    var drift: CGFloat = CGFloat.random(in: -20...20)
}

struct FloatingHeartView: View {
    let heart: FloatingHeart
    var reduceMotion: Bool
    @State private var rise = false

    var body: some View {
        let motion = LiveHeartMotion.make(reduceMotion: reduceMotion, risen: rise, xJitter: Double(heart.xJitter), drift: Double(heart.drift))
        Image(systemName: "heart.fill")
            .font(.system(size: 28))
            .foregroundStyle(.pink)
            .shadow(color: .pink.opacity(0.5), radius: 6)
            .offset(x: motion.offsetX, y: motion.offsetY)
            .opacity(motion.opacity)
            .scaleEffect(motion.scale)
            .accessibilityHidden(true)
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
