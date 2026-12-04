import AVFoundation
import Combine
import SwiftUI
import UIKit

// Round 12 calls UI: reconnecting banner, minimised call pill, incoming-call quick actions,
// flip-camera animation, call details and call back. UI only — nothing here places a call on
// its own; every call goes through `CallsActions.call`, which is gated on the server's calls
// capability ("Calling is coming soon" otherwise).

// MARK: - Pure helpers (tested)

enum CallReconnect {
    /// Whole seconds left in the server's reconnect grace window (never negative).
    nonisolated static func remainingSeconds(startedAt: Date, graceMs: Int, now: Date) -> Int {
        let left = Double(max(0, graceMs)) / 1000 - now.timeIntervalSince(startedAt)
        return max(0, Int(left.rounded(.up)))
    }

    /// 0…1 of the grace window used, for the banner's progress bar.
    nonisolated static func fractionUsed(startedAt: Date, graceMs: Int, now: Date) -> Double {
        guard graceMs > 0 else { return 1 }
        return min(max(now.timeIntervalSince(startedAt) * 1000 / Double(graceMs), 0), 1)
    }

    nonisolated static func detail(remaining: Int) -> String {
        remaining > 0 ? "Trying for another \(remaining)s. Your call carries on when the connection is back."
                      : "Still trying to get your connection back."
    }
}

enum CallDetailCopy {
    /// "Outgoing video call", "Missed voice call", "Declined voice call".
    nonisolated static func title(_ record: CallRecord) -> String {
        let kind = record.mediaKind == .video ? "video call" : "voice call"
        let incoming = record.direction == .incoming
        switch record.state {
        case .missed where incoming, .cancelled where incoming: return "Missed \(kind)"
        case .declined: return incoming ? "Declined \(kind)" : "\(kind.capitalizedFirst) declined"
        case .failed: return "\(kind.capitalizedFirst) failed"
        default: return (record.direction == .outgoing ? "Outgoing " : "Incoming ") + kind
        }
    }

    /// Talk time when the call connected, otherwise the outcome ("No answer", "Cancelled").
    nonisolated static func outcome(_ record: CallRecord) -> String {
        if let ms = record.durationMs, ms > 0 { return CallCopy.duration(ms: ms) }
        switch record.state {
        case .missed: return record.direction == .incoming ? "Missed" : "No answer"
        case .cancelled: return record.direction == .incoming ? "Missed" : "Cancelled"
        case .declined: return "Declined"
        case .failed: return "Failed"
        default: return "Not connected"
        }
    }

    /// Calls worth calling back: anything that didn't connect, newest first.
    nonisolated static func needsCallBack(_ record: CallRecord) -> Bool {
        (record.durationMs ?? 0) == 0 && record.state.isTerminal
    }
}

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

/// Settings › Calls › "Picture in Picture when you leave Modula" (on by default, like FaceTime).
enum CallPictureInPicturePreference {
    static let key = "calls.autoPictureInPicture"
    nonisolated static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? true
    }
}

// MARK: - Reconnecting banner

/// Shown over the call screen while the call is reconnecting: what's happening, how long the app
/// keeps trying (the server's reconnect grace window) and a quiet progress bar. Its own clock
/// starts when it appears, so the call screen doesn't need to track the phase change.
struct CallReconnectingBanner: View {
    let graceMs: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var startedAt = Date()

    var body: some View {
        TimelineView(.periodic(from: startedAt, by: 1)) { context in
            let remaining = CallReconnect.remainingSeconds(startedAt: startedAt, graceMs: graceMs, now: context.date)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Image(systemName: "wifi.exclamationmark")
                        .font(.body.weight(.semibold))
                        .symbolEffect(.pulse, options: .repeating, isActive: !reduceMotion)
                    Text("Reconnecting…")
                        .font(.subheadline.weight(.semibold))
                    Spacer(minLength: 0)
                }
                Text(CallReconnect.detail(remaining: remaining))
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.8))
                    .fixedSize(horizontal: false, vertical: true)
                ProgressView(value: CallReconnect.fractionUsed(startedAt: startedAt, graceMs: graceMs, now: context.date))
                    .tint(.white)
                    .animation(reduceMotion ? nil : .linear(duration: 1), value: remaining)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Reconnecting. " + CallReconnect.detail(remaining: remaining))
        }
        .foregroundStyle(.white)
        .padding(14)
        .modulaGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: false)
        .environment(\.colorScheme, .dark)
        .accessibilityAddTraits(.updatesFrequently)
        .accessibilityIdentifier("calls.reconnecting")
    }
}

// MARK: - Minimised call pill

/// The call while you browse the app (voice calls, or video before remote video arrives):
/// a Liquid Glass capsule with a live dot, the person, the live status/duration, and Mute and End
/// right on it. Tap the name to go back to the full call.
struct CallMinimisedPill: View {
    let session: CallManager.Session
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false
    private var calls: CallManager { CallManager.shared }
    private var media: CallMediaEngine? { calls.media }
    private var reconnecting: Bool { session.phase == .reconnecting }

    var body: some View {
        HStack(spacing: 10) {
            Button {
                HapticEngine.shared.play(.navigation)
                calls.isMinimized = false
            } label: {
                HStack(spacing: 10) {
                    Circle()
                        .fill(reconnecting ? Color.orange : Color.green)
                        .frame(width: 8, height: 8)
                        // C2 S2: the dot colour animates on reconnect.
                        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: reconnecting)
                        .scaleEffect(pulse && !reduceMotion ? 1.35 : 1)
                        .opacity(pulse && !reduceMotion ? 0.6 : 1)
                        .accessibilityHidden(true)
                    ModulaAvatar(initials: session.record.other.initials, url: session.record.other.avatarURL, size: 26, name: session.record.other.name)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(session.record.other.name)
                            .font(.footnote.weight(.semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                        CallStatusText(session: session)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(CallPressStyle())
            .accessibilityLabel("Return to call with \(session.record.other.name)")
            Spacer(minLength: 4)
            pillButton(symbol: media?.isMuted == true ? "mic.slash.fill" : "mic.fill",
                       label: media?.isMuted == true ? "Unmute" : "Mute",
                       on: media?.isMuted == true) { calls.toggleMute() }
                .disabled(media == nil)
            Button {
                HapticEngine.shared.play(.selection)
                calls.hangUp()
            } label: {
                Image(systemName: "phone.down.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(Color.red, in: Circle())
            }
            .buttonStyle(CallPressStyle())
            .accessibilityLabel("End call")
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .modulaGlass(in: Capsule(), interactive: true)
        .frame(maxWidth: 420)
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 1.1).repeatForever(autoreverses: true)) { pulse = true }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("calls.pill")
    }

    private func pillButton(symbol: String, label: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button {
            HapticEngine.shared.play(.selection)
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(on ? Color.modulaOnPrimary : Color.primary)
                .frame(width: 36, height: 36)
                .background { if on { Circle().fill(Color.modulaPrimaryFill) } }
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(CallPressStyle())
        .accessibilityLabel(label)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: - Incoming call quick actions

/// Under the caller's name while a call rings: "Message" declines and opens your chat with them
/// (nothing is sent), and the call kind is spelled out on glass so it reads at a glance.
struct CallIncomingQuickActions: View {
    let session: CallManager.Session
    @Environment(AppEnvironment.self) private var app: AppEnvironment?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var calls: CallManager { CallManager.shared }

    var body: some View {
        HStack(spacing: 12) {
            Label(session.record.mediaKind == .video ? "Modula video" : "Modula audio",
                  systemImage: session.record.mediaKind == .video ? "video.fill" : "phone.fill")
                .font(.footnote.weight(.semibold))
                .padding(.horizontal, 14)
                .frame(minHeight: 40)
                .modulaGlass(in: Capsule(), interactive: false)
                .accessibilityLabel(session.record.mediaKind == .video ? "Modula video call" : "Modula voice call")
                // C2 S3: the chips stagger in.
                .modulaAppear(delay: reduceMotion ? 0 : 0)
            Button {
                HapticEngine.shared.play(.selection)
                let conversationID = session.record.conversationID
                calls.hangUp()
                app?.navigation.push(.messages(.conversation(conversationID)))
            } label: {
                Label("Message", systemImage: "message.fill")
                    .font(.footnote.weight(.semibold))
                    .padding(.horizontal, 16)
                    .frame(minHeight: 40)
                    .contentShape(Capsule())
            }
            .buttonStyle(CallPressStyle())
            .modulaGlass(in: Capsule(), interactive: true)
            .modulaAppear(delay: reduceMotion ? 0 : 0.06)
            .accessibilityLabel("Decline and message \(session.record.other.name)")
            .accessibilityIdentifier("calls.incoming.message")
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
    }
}

// MARK: - Flip camera animation

/// The self-view turns over when the camera flips (front ↔ back), like FaceTime. Under Reduce
/// Motion it cross-fades instead.
struct CallFlipCameraEffect: ViewModifier {
    let isFront: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var angle: Double = 0
    @State private var fade = 1.0

    func body(content: Content) -> some View {
        content
            .rotation3DEffect(.degrees(angle), axis: (x: 0, y: 1, z: 0), perspective: 0.5)
            .opacity(fade)
            .onChange(of: isFront) { _, _ in
                if reduceMotion {
                    fade = 0.2
                    withAnimation(.easeOut(duration: 0.2)) { fade = 1 }
                } else {
                    angle = 0
                    withAnimation(.easeInOut(duration: 0.45)) { angle = 180 } completion: { angle = 0 }
                    fade = 0.55
                    withAnimation(.easeOut(duration: 0.45)) { fade = 1 }
                }
            }
    }
}

// MARK: - Call details

/// Every call in a Recents row (a group of consecutive calls), with outcome, talk time, your note,
/// and Call back (voice / video) and Message. Calling back uses the same gated path as the row.
struct CallDetailSheet: View {
    let records: [CallRecord]
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var latest: CallRecord? { records.first }

    var body: some View {
        NavigationStack {
            ScrollView {
                if let latest {
                    VStack(spacing: 20) {
                        VStack(spacing: 10) {
                            ModulaAvatar(initials: latest.other.initials, url: latest.other.avatarURL, size: 84, name: latest.other.name)
                            Text(latest.other.name)
                                .font(.title2.weight(.semibold))
                                .multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true)
                            if !latest.other.handle.isEmpty {
                                Text("@\(latest.other.handle)").font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        // C2 S1: header / actions / history stagger in.
                        .modulaAppear(delay: reduceMotion ? 0 : 0)
                        actions(latest)
                            .modulaAppear(delay: reduceMotion ? 0 : 0.05)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(latest.createdAt.formatted(date: .complete, time: .omitted))
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.bottom, 8)
                            ForEach(records) { record in
                                row(record)
                                if record.id != records.last?.id { Divider().opacity(0.4) }
                            }
                        }
                        .padding(16)
                        .modulaGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous), interactive: false)
                        .modulaAppear(delay: reduceMotion ? 0 : 0.1)
                    }
                    .padding(.horizontal, ModulaLayout.contentInset)
                    .padding(.vertical, 16)
                }
            }
            .navigationTitle("Call Details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.medium, .large])
        .accessibilityIdentifier("calls.detail")
    }

    private func actions(_ record: CallRecord) -> some View {
        HStack(spacing: 12) {
            actionButton("Call back", symbol: "phone.fill", primary: record.mediaKind == .audio) {
                dismiss()
                CallsActions.call(record.conversationID, kind: .audio, app: app)
            }
            actionButton("Video", symbol: "video.fill", primary: record.mediaKind == .video) {
                dismiss()
                CallsActions.call(record.conversationID, kind: .video, app: app)
            }
            actionButton("Message", symbol: "message.fill", primary: false) {
                dismiss()
                app.navigation.push(.messages(.conversation(record.conversationID)))
            }
        }
    }

    /// Black/white for the way they last called (the primary call back), glass for the others.
    private func actionButton(_ title: String, symbol: String, primary: Bool, action: @escaping () -> Void) -> some View {
        Button {
            HapticEngine.shared.play(.selection)
            action()
        } label: {
            VStack(spacing: 6) {
                Image(systemName: symbol).font(.body.weight(.semibold))
                Text(title).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(primary ? Color.modulaOnPrimary : Color.primary)
            .frame(maxWidth: .infinity, minHeight: 58)
            .background { if primary { RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.modulaPrimaryFill) } }
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(CallPressStyle())
        .modulaGlass(in: RoundedRectangle(cornerRadius: 16, style: .continuous), interactive: !primary)
    }

    private func row(_ record: CallRecord) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: record.mediaKind == .video ? "video" : (record.direction == .outgoing ? "phone.arrow.up.right" : "phone.arrow.down.left"))
                .font(.footnote.weight(.semibold))
                // C2 S1: missed rows get the red icon tint, like Recents.
                .foregroundStyle(CallCopy.isMissed(record) ? .red : .secondary)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(CallDetailCopy.title(record))
                    .font(.subheadline.weight(CallCopy.isMissed(record) ? .bold : .regular))
                    .fixedSize(horizontal: false, vertical: true)
                Text(record.createdAt.formatted(date: .omitted, time: .shortened))
                    .font(.caption).foregroundStyle(.secondary)
                if let note = CallNotesStore.shared.note(for: record.id) {
                    Label(note, systemImage: "note.text")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            Text(CallDetailCopy.outcome(record))
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize()
        }
        .padding(.vertical, 10)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Audio route

enum CallAudioRoute {
    /// SF Symbol for an output port, so the audio panel shows *where* sound is going at a glance.
    nonisolated static func symbol(for port: AVAudioSession.Port?) -> String {
        switch port {
        case .builtInSpeaker?: return "speaker.wave.2.fill"
        case .headphones?: return "headphones"
        case .bluetoothA2DP?, .bluetoothHFP?, .bluetoothLE?: return "airpods"
        case .carAudio?: return "car.fill"
        case .airPlay?: return "airplayaudio"
        case .HDMI?: return "tv"
        case .usbAudio?: return "cable.connector"
        default: return "iphone"
        }
    }
}

/// The live audio output (name + icon). Updates when you connect AirPods, plug in headphones or
/// switch to the speaker — the old label was read once and went stale.
struct CallAudioRouteLabel: View {
    @State private var name = CallMediaEngine.currentAudioRouteName()
    @State private var port = AVAudioSession.sharedInstance().currentRoute.outputs.first?.portType

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: CallAudioRoute.symbol(for: port))
                .font(.subheadline.weight(.semibold))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text("Audio output")
                    .font(.subheadline.weight(.semibold))
                Text(name)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.7))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.routeChangeNotification).receive(on: RunLoop.main)) { _ in
            name = CallMediaEngine.currentAudioRouteName()
            port = AVAudioSession.sharedInstance().currentRoute.outputs.first?.portType
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Audio output, \(name)")
    }
}
