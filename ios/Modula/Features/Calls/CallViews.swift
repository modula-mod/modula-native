import SwiftUI
import UIKit
import AVKit
import AudioToolbox
import Contacts
import Photos
@preconcurrency import WebRTC

// MARK: - Host

/// App-wide call surface. Generic: it only reads `CallManager` and knows nothing about the
/// screen underneath. Crisp, no-bounce transitions; plain fades under Reduce Motion.
struct CallOverlayHost: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var calls: CallManager { CallManager.shared }

    func body(content: Content) -> some View {
        content
            .overlay {
                if let session = calls.session, !calls.isMinimized {
                    CallScreen(session: session)
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.98)))
                        .zIndex(10)
                }
            }
            .overlay(alignment: .top) {
                // While system PiP is up, the system window IS the call surface —
                // the app shows neither the pill nor its own floating window.
                if let session = calls.session, calls.isMinimized, !CallPiPController.shared.isSystemPiPActive {
                    if session.record.mediaKind == .video, calls.media?.remoteVideoTrack != nil,
                       calls.media?.isVoiceOnly != true,
                       session.phase == .active || session.phase == .reconnecting {
                        CallFloatingVideoWindow(session: session)
                            .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
                            .zIndex(11)
                    } else {
                        // Round 12: glass pill with Mute and End on it (was a green "return to call" capsule).
                        CallMinimisedPill(session: session)
                            .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
                            .zIndex(11)
                    }
                }
            }
            .onChange(of: calls.media?.remoteVideoTrack) { _, track in
                // The remote track can be replaced mid-call (renegotiation); system
                // PiP must follow the new track or its video freezes.
                CallPiPController.shared.remoteTrackDidChange(track)
            }
            .animation(reduceMotion ? .easeOut(duration: 0.15) : .smooth(duration: 0.28), value: calls.session?.record.id)
            .animation(reduceMotion ? .easeOut(duration: 0.15) : .smooth(duration: 0.24), value: calls.isMinimized)
            .alert(
                "Call",
                isPresented: Binding(get: { calls.lastError != nil && calls.session == nil }, set: { if !$0 { calls.dismissError() } }),
                actions: { Button("OK", role: .cancel) { calls.dismissError() } },
                message: { Text(calls.lastError ?? "") }
            )
    }
}

// MARK: - Full-screen call

struct CallScreen: View {
    let session: CallManager.Session
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Which corner the self-view box is snapped to. The corner — not an absolute
    /// point — is the source of truth, so rotation and size changes keep the box
    /// in the same corner.
    @State private var selfViewCorner: CallSelfViewCorner = .topTrailing
    /// Live drag translation while the self-view is being dragged; reset on release.
    @State private var selfViewDrag: CGSize = .zero
    /// C2 V6: true while the self-view is being dragged (drives the lift).
    @State private var selfViewDragging = false
    /// Tap-to-hide: the top bar and controls fade out, leaving just the video.
    @State private var controlsHidden = false
    /// In-call keypad / audio panels replace the control rows (Phone-style).
    @State private var showKeypad = false
    @State private var showAudioPanel = false
    /// DTMF tones sent during this call, shown in the keypad for feedback.
    @State private var dialedTones = ""
    private var calls: CallManager { CallManager.shared }
    private var media: CallMediaEngine? { calls.media }
    private var record: CallRecord { session.record }
    private var showsRemoteVideo: Bool {
        record.mediaKind == .video && media?.remoteVideoTrack != nil && media?.isVoiceOnly != true
            && (session.phase == .active || session.phase == .reconnecting)
    }

    /// The answer/decline buttons must never be hidden, and the ended screen
    /// dismisses itself after ~1.2s, so the hide gesture only applies while the
    /// call is live (ringing, connecting, active, reconnecting).
    private var canHideControls: Bool {
        switch session.phase {
        case .outgoingRinging, .connecting, .active, .reconnecting: true
        case .incomingRinging, .ended: false
        }
    }

    private var hideAnimation: Animation {
        reduceMotion ? .easeOut(duration: 0.12) : .easeInOut(duration: 0.25)
    }

    var body: some View {
        ZStack {
            backdrop
                .ignoresSafeArea()
                .onTapGesture {
                    guard canHideControls else { return }
                    controlsHidden.toggle()
                }
            VStack(spacing: 0) {
                topBar
                    .opacity(controlsHidden ? 0 : 1)
                    .allowsHitTesting(!controlsHidden)
                    // Find 292A: invisible controls leave the accessibility tree too,
                    // so dwell, VoiceOver and Voice Control cannot land on them.
                    .accessibilityHidden(controlsHidden)
                if !showsRemoteVideo { identity.padding(.top, 48).transition(.opacity) }
                Spacer(minLength: 24)
                controls
                    .padding(.bottom, 28)
                    .opacity(controlsHidden ? 0 : 1)
                    .allowsHitTesting(!controlsHidden)
                    .accessibilityHidden(controlsHidden)
            }
            .padding(.horizontal, 24)
            // Find 292A: the pill is the labelled way back whenever controls are
            // hidden. Voice calls used to have none at all -- only the unlabelled
            // backdrop tap -- so hiding them there had no accessible return.
            if controlsHidden {
                hiddenStatusPill
            }
            if record.mediaKind == .video, let local = media?.localVideoTrack, media?.isCameraOn == true {
                selfView(track: local)
            }
        }
        .animation(hideAnimation, value: controlsHidden)
        // Polish: ringing → connecting → active morphs (answer buttons give way to the control rows,
        // the remote video fades up) instead of snapping between layouts.
        .animation(reduceMotion ? nil : .smooth(duration: 0.35), value: session.phase)
        .animation(reduceMotion ? nil : .smooth(duration: 0.35), value: showsRemoteVideo)
        .onChange(of: session.phase) { _, newPhase in
            // Never hide the answer buttons, and never hide on the ended screen.
            if newPhase == .incomingRinging { controlsHidden = false }
            if case .ended = newPhase { controlsHidden = false }
        }
        // Dark for this subtree only; `preferredColorScheme` would flip the whole window.
        .environment(\.colorScheme, .dark)
        .accessibilityIdentifier("calls.screen")
        // Round 12: what's happening while the link drops, and how long Modula keeps trying.
        .overlay(alignment: .top) {
            if session.phase == .reconnecting {
                CallReconnectingBanner(graceMs: calls.capabilities.reconnectGraceMs)
                    .padding(.horizontal, 20)
                    .padding(.top, 60)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
            }
        }
        // Round 12: incoming-call quick actions sit above Decline / Accept.
        .overlay(alignment: .bottom) {
            if session.phase == .incomingRinging {
                CallIncomingQuickActions(session: session)
                    .padding(.bottom, 150)
                    .transition(.opacity)
            }
        }
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .smooth(duration: 0.3), value: session.phase == .reconnecting)
    }

    @ViewBuilder
    private var backdrop: some View {
        if showsRemoteVideo, let remote = media?.remoteVideoTrack {
            CallVideoView(track: remote, mirrored: false)
                .overlay(alignment: .top) {
                    LinearGradient(colors: [.black.opacity(0.55), .clear], startPoint: .top, endPoint: .bottom).frame(height: 180)
                }
                .overlay(alignment: .bottom) {
                    LinearGradient(colors: [.clear, .black.opacity(0.6)], startPoint: .top, endPoint: .bottom).frame(height: 260)
                }
        } else {
            ZStack {
                Color.black
                if let url = record.other.avatarURL {
                    // Speed: the shared avatar cache, downsampled (it's blurred 60 pt anyway) instead of an
                    // uncached full-size AsyncImage download every time the call screen appears.
                    ModulaRemoteImage(url: url, cacheKey: "avatar:\(url.path)", maximumPixelSize: 240) { phase in
                        if case .success(let image) = phase { Image(uiImage: image).resizable().scaledToFill() } else { Color.clear }
                    }
                    .blur(radius: 60)
                    .opacity(0.55)
                }
                LinearGradient(colors: [.black.opacity(0.2), .black.opacity(0.75)], startPoint: .top, endPoint: .bottom)
            }
        }
    }

    /// The local camera box. Draggable: it follows the finger, then snaps to the
    /// nearest corner (always clear of the top bar and the call controls). The box
    /// is positioned by centre inside a full-screen GeometryReader, so the corner
    /// survives rotation and size changes. Tapping it does nothing on its own —
    /// a tap on the video (including the box) toggles the controls, same as
    /// tapping the remote video.
    @ViewBuilder
    private func selfView(track: RTCVideoTrack) -> some View {
        GeometryReader { proxy in
            CallVideoView(track: track, mirrored: media?.isFrontCamera ?? true)
                .frame(width: CallSelfViewCorner.width, height: CallSelfViewCorner.height)
                // Round 12: the self-view turns over when the camera flips.
                .modifier(CallFlipCameraEffect(isFront: media?.isFrontCamera ?? true))
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.white.opacity(0.18)))
                // C2 V6: the box lifts while it is dragged, then settles on snap.
                .scaleEffect(selfViewDragging && !reduceMotion ? 1.04 : 1)
                .shadow(color: .black.opacity(selfViewDragging && !reduceMotion ? 0.5 : 0.35),
                        radius: selfViewDragging && !reduceMotion ? 18 : 12,
                        y: selfViewDragging && !reduceMotion ? 10 : 6)
                .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: selfViewDragging)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Your camera")
                .accessibilityHint("Drag to move your video, or use the Move your video action")
                // Find 292A: before position, so the element is the box itself.
                // Drag is not the only way to move it. One named action
                // cycles the corners; no new visible chrome.
                .accessibilityAction(named: "Move your video") {
                    let move = {
                        selfViewCorner = selfViewCorner.next
                        selfViewDrag = .zero
                        selfViewDragging = false
                    }
                    if reduceMotion { move() } else { withAnimation(.smooth(duration: 0.25)) { move() } }
                }
                .position(selfViewCenter(in: proxy))
                .gesture(selfViewDragGesture(in: proxy))
                .transition(.opacity)
        }
    }

    private func selfViewCenter(in proxy: GeometryProxy) -> CGPoint {
        let size = proxy.size
        let safe = proxy.safeAreaInsets
        let base = selfViewCorner.centre(in: size, safe: safe)
        // While dragging the box follows the finger, clamped so it cannot leave
        // the screen. On release it snaps back to a corner (see the gesture).
        let x = min(max(base.x + selfViewDrag.width, CallSelfViewCorner.halfWidth),
                    size.width - CallSelfViewCorner.halfWidth)
        let y = min(max(base.y + selfViewDrag.height, CallSelfViewCorner.halfHeight),
                    size.height - CallSelfViewCorner.halfHeight)
        return CGPoint(x: x, y: y)
    }

    private func selfViewDragGesture(in proxy: GeometryProxy) -> some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { value in
                selfViewDrag = value.translation
                selfViewDragging = true
            }
            .onEnded { value in
                let size = proxy.size
                let safe = proxy.safeAreaInsets
                let base = selfViewCorner.centre(in: size, safe: safe)
                let dropped = CGPoint(x: base.x + value.translation.width,
                                      y: base.y + value.translation.height)
                let nearest = CallSelfViewCorner.nearest(to: dropped, in: size, safe: safe)
                let snap = {
                    selfViewCorner = nearest
                    selfViewDrag = .zero
                    selfViewDragging = false
                }
                if reduceMotion {
                    snap()
                } else {
                    withAnimation(reduceMotion ? nil : .smooth(duration: 0.25)) { snap() }
                }
            }
    }

    /// Name + status/duration while the controls are hidden, so the screen never
    /// looks dead and the user can still see the call is live. Tapping anywhere
    /// brings the controls back for fingers; find 292A makes the pill itself a
    /// real, labelled button so dwell, VoiceOver and Voice Control have a target
    /// too. The full-screen frame sits outside the button, so the target is the
    /// pill, not the whole screen. Visible text is unchanged.
    private var hiddenStatusPill: some View {
        Button {
            controlsHidden = false
        } label: {
            VStack(alignment: .center, spacing: 2) {
                Text(record.other.name).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
                CallStatusText(session: session).font(.caption)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Capsule())
            .modulaGlass(in: Capsule(), interactive: false)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Show call controls")
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(.top, 12)
        .transition(.opacity)
    }

    private var topBar: some View {
        HStack {
            if session.phase != .incomingRinging, !isEnded {
                Button {
                    calls.isMinimized = true
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.body.weight(.semibold))
                        .frame(width: 44, height: 44)
                        .modulaGlass(in: Circle(), interactive: true)
                }
                .buttonStyle(CallPressStyle())
                .accessibilityLabel("Minimise call")
            }
            Spacer()
            if showsRemoteVideo {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(record.other.name).font(.subheadline.weight(.semibold)).lineLimit(2).multilineTextAlignment(.trailing)
                    HStack(spacing: 6) {
                        if session.phase == .active, let quality = media?.linkQuality {
                            CallQualityBadge(quality: quality, compact: true)
                        }
                        CallStatusText(session: session).font(.caption)
                    }
                }
            }
        }
        .foregroundStyle(.white)
        .frame(height: 52)
    }

    private var identity: some View {
        VStack(spacing: 14) {
            ModulaAvatar(initials: record.other.initials, url: record.other.avatarURL, size: 112, name: record.other.name)
                // Background, so the ripple never changes the screen's layout.
                .background {
                    CallRingingPulse(active: session.phase == .incomingRinging || session.phase == .outgoingRinging, diameter: 112)
                }
            VStack(spacing: 4) {
                Text(record.other.name)
                    .font(.title2.weight(.semibold))
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
                    .minimumScaleFactor(0.7)
                if !record.other.handle.isEmpty {
                    Text("@\(record.other.handle)")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.6))
                        .lineLimit(1)
                }
            }
            CallStatusText(session: session)
                .font(.callout)
                .foregroundStyle(.white.opacity(0.75))
            if session.phase == .active, let quality = media?.linkQuality {
                CallQualityBadge(quality: quality)
                    .transition(.opacity)
            }
        }
        .foregroundStyle(.white)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: media?.linkQuality)
        .accessibilityElement(children: .combine)
    }

    private var isEnded: Bool {
        if case .ended = session.phase { return true }
        return false
    }

    @ViewBuilder
    private var controls: some View {
        if session.phase == .incomingRinging {
            HStack(spacing: 72) {
                CallControlButton(symbol: "phone.down.fill", title: "Decline", style: .destructive) { calls.hangUp() }
                CallControlButton(symbol: record.mediaKind == .video ? "video.fill" : "phone.fill", title: "Accept", style: .accept) { calls.answer() }
            }
            .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.92, anchor: .bottom)))
        } else if isEnded {
            // A status, not a control: an ended call offers nothing to
            // tap, so it renders as a static label in the control's place.
            VStack(spacing: 8) {
                Image(systemName: "phone.down.fill")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 66, height: 66)
                    .background { Circle().fill(Color.red) }
                Text("Ended")
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.85))
            }
            .opacity(0.5)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Call ended")
        } else {
            VStack(spacing: 28) {
                if showKeypad {
                    inCallKeypad
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.96, anchor: .bottom)))
                } else if showAudioPanel {
                    audioPanel
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.96, anchor: .bottom)))
                } else {
                    VStack(spacing: 28) {
                        HStack(spacing: 22) {
                            CallControlButton(symbol: media?.isMuted == true ? "mic.slash.fill" : "mic.fill", title: "Mute",
                                              style: .toggle(media?.isMuted == true)) { calls.toggleMute() }
                            CallControlButton(symbol: "speaker.wave.2.fill", title: "Speaker",
                                              style: .toggle(media?.isSpeakerOn == true)) { calls.toggleSpeaker() }
                            CallControlButton(symbol: "circle.grid.3x3.fill", title: "Keypad",
                                              style: .toggle(false)) { showKeypad = true }
                                .disabled(media?.canSendDTMF != true)
                            CallControlButton(symbol: "hifispeaker.fill", title: "Audio",
                                              style: .toggle(false)) { showAudioPanel = true }
                        }
                        if record.mediaKind == .video {
                            HStack(spacing: 22) {
                                CallControlButton(symbol: media?.isCameraOn == false ? "video.slash.fill" : "video.fill", title: "Camera",
                                                  style: .toggle(media?.isCameraOn == false)) { calls.toggleCamera() }
                                CallControlButton(symbol: "arrow.triangle.2.circlepath.camera.fill", title: "Flip", style: .toggle(false)) { calls.flipCamera() }
                                    .disabled(media?.isCameraOn != true)
                                if media?.isVoiceOnly == true {
                                    CallControlButton(symbol: "video.fill", title: "Video",
                                                      style: .toggle(true)) { calls.switchToVideo() }
                                } else {
                                    CallControlButton(symbol: "video.slash.fill", title: "Voice",
                                                      style: .toggle(false)) { calls.switchToVoiceOnly() }
                                }
                                CallControlButton(symbol: "pip.enter", title: "Pop out", style: .toggle(false)) {
                                    CallPiPController.shared.startSystemPiP()
                                }
                                .disabled(!CallPiPController.shared.canStartSystemPiP)
                            }
                        }
                    }
                    // Media controls wait for the engine; End is always available.
                    .disabled(media == nil)
                    .transition(.opacity)
                }
                CallControlButton(symbol: "phone.down.fill", title: "End", style: .destructive) { calls.hangUp() }
            }
            // Polish: keypad and audio panels cross-fade in place of the control rows instead of snapping.
            .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: showKeypad)
            .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: showAudioPanel)
        }
    }

    /// In-call DTMF keypad (Phone-style). Tapping a key plays the local tone and
    /// sends the tone to the far end over WebRTC, so it works with IVR menus and
    /// conference codes. The tones sent are shown for feedback.
    private var inCallKeypad: some View {
        VStack(spacing: 14) {
            Text(dialedTones.isEmpty ? "Keypad" : dialedTones)
                .font(.title3.monospacedDigit())
                .foregroundStyle(.white)
                .lineLimit(1)
                // No truncation: a long tone string shrinks to fit instead of ending in "…".
                .minimumScaleFactor(0.5)
                .contentTransition(.numericText())
                .frame(height: 30)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(80), spacing: 12), count: 3), spacing: 12) {
                ForEach(Array([("1", ""), ("2", "ABC"), ("3", "DEF"),
                               ("4", "GHI"), ("5", "JKL"), ("6", "MNO"),
                               ("7", "PQRS"), ("8", "TUV"), ("9", "WXYZ"),
                               ("*", ""), ("0", "+"), ("#", "")].enumerated()), id: \.element.0) { index, key in
                    CallsKeypadKey(digit: key.0, letters: key.1) {
                        calls.sendDTMF(key.0)
                        if dialedTones.count < 24 { dialedTones.append(key.0) }
                    }
                    .modulaAppear(delay: reduceMotion ? 0 : Double(index) * 0.02)
                }
            }
            Button("Hide keypad") {
                showKeypad = false
                dialedTones = ""
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white.opacity(0.85))
            .padding(.top, 2)
        }
    }

    /// Audio output: current route, speaker shortcut, and the system route picker
    /// (Bluetooth, AirPlay, earpiece) — the system owns the list, so it can never
    /// show a route that isn't really there.
    private var audioPanel: some View {
        VStack(spacing: 16) {
            HStack(spacing: 12) {
                // Round 12: live route with an icon (AirPods, speaker, car…); it used to be read once.
                CallAudioRouteLabel()
                Spacer()
                CallAudioRoutePicker()
            }
            .padding(.horizontal, 6)
            HStack(spacing: 22) {
                CallControlButton(symbol: "speaker.wave.2.fill", title: "Speaker",
                                  style: .toggle(media?.isSpeakerOn == true)) { calls.toggleSpeaker() }
                CallControlButton(symbol: media?.isMuted == true ? "mic.slash.fill" : "mic.fill", title: "Mute",
                                  style: .toggle(media?.isMuted == true)) { calls.toggleMute() }
            }
            .disabled(media == nil)
            Button {
                showAudioPanel = false
            } label: {
                Text("Done")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    // Find 292A: bare text was well under a 44pt target.
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
        }
    }
}

/// The four corners the self-view box snaps to. The bottom corners sit above the
/// call controls so the box never covers End; the top corners sit below the top
/// bar. The corner — not an absolute point — is the source of truth, so rotation
/// and size changes keep the box in the same corner.
enum CallSelfViewCorner: Equatable {
    case topLeading, topTrailing, bottomLeading, bottomTrailing

    static let width: CGFloat = 104
    static let height: CGFloat = 152
    static let halfWidth: CGFloat = width / 2
    static let halfHeight: CGFloat = height / 2
    /// Gap between the box and the screen edge.
    static let margin: CGFloat = 16
    /// The top bar is 52pt high; the box starts just below it.
    static let topClearance: CGFloat = 56
    /// The control cluster (two button rows + spacing + bottom padding) is
    /// ~234pt tall; the box sits 14pt above it so it never covers End.
    static let bottomClearance: CGFloat = 248

    /// Centre of the box for this corner, inside `size` with `safe` area insets.
    func centre(in size: CGSize, safe: EdgeInsets) -> CGPoint {
        let topY = safe.top + Self.topClearance + Self.halfHeight
        let bottomY = size.height - safe.bottom - Self.bottomClearance - Self.halfHeight
        let leadingX = safe.leading + Self.margin + Self.halfWidth
        let trailingX = size.width - safe.trailing - Self.margin - Self.halfWidth
        // On short screens (e.g. landscape) the bottom row has no room above the
        // controls, so it collapses onto the top row rather than going off-screen.
        let y = self == .topLeading || self == .topTrailing ? topY : max(bottomY, topY)
        let x = self == .topLeading || self == .bottomLeading ? leadingX : trailingX
        return CGPoint(x: x, y: y)
    }

    /// Find 292A: the next corner for the named Move your video action. One
    /// fixed cycle through all four corners and back, so repeated use always
    /// reaches every corner and never stays put.
    nonisolated var next: CallSelfViewCorner {
        switch self {
        case .topLeading: .topTrailing
        case .topTrailing: .bottomTrailing
        case .bottomTrailing: .bottomLeading
        case .bottomLeading: .topLeading
        }
    }

    static func nearest(to point: CGPoint, in size: CGSize, safe: EdgeInsets) -> CallSelfViewCorner {
        let corners: [CallSelfViewCorner] = [.topLeading, .topTrailing, .bottomLeading, .bottomTrailing]
        return corners.min(by: { a, b in
            let ca = a.centre(in: size, safe: safe)
            let cb = b.centre(in: size, safe: safe)
            let da = (point.x - ca.x) * (point.x - ca.x) + (point.y - ca.y) * (point.y - ca.y)
            let db = (point.x - cb.x) * (point.x - cb.x) + (point.y - cb.y) * (point.y - cb.y)
            return da < db
        }) ?? .topTrailing
    }
}

/// Signal bars for the live link quality. The full badge spells out the state only when it isn't good, so a
/// healthy call stays quiet; `compact` is just the bars (video top bar).
struct CallQualityBadge: View {
    let quality: CallLinkQuality
    var compact = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "cellularbars", variableValue: quality.bars)
                .font(compact ? .caption : .footnote)
                .symbolRenderingMode(.hierarchical)
                // C2 V5: the bars morph when the link changes.
                .contentTransition(.symbolEffect(.replace))
            if !compact, quality != .good {
                Text(quality.label).font(.footnote.weight(.semibold))
            }
        }
        .foregroundStyle(.white.opacity(quality == .poor ? 1 : 0.8))
        .padding(.horizontal, compact || quality == .good ? 0 : 10)
        .padding(.vertical, compact || quality == .good ? 0 : 5)
        .background {
            if !compact, quality != .good { Capsule().fill(.ultraThinMaterial) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(quality.label)
        // C2 V5: animate the badge when the link quality changes.
        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: quality)
    }
}

/// Soft rings that ripple out from the avatar while a call rings (incoming or outgoing). Phase-driven at 30 fps and
/// paused when not ringing; under Reduce Motion a single still ring marks the ringing state instead.
struct CallRingingPulse: View {
    let active: Bool
    let diameter: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Round 23 speed: no ripple frames while the app is in the background (CallKit shows its own UI).
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if !active {
                Color.clear
            } else if reduceMotion {
                Circle().stroke(.white.opacity(0.28), lineWidth: 1.5).frame(width: diameter * 1.25, height: diameter * 1.25)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: scenePhase != .active)) { context in
                    let t = context.date.timeIntervalSinceReferenceDate
                    ZStack {
                        ForEach(0..<3, id: \.self) { i in
                            let p = Self.phase(t, ring: i)
                            Circle()
                                .stroke(.white.opacity(0.32 * (1 - p)), lineWidth: 1.5)
                                .frame(width: diameter, height: diameter)
                                .scaleEffect(1 + 0.75 * p)
                        }
                    }
                }
            }
        }
        .frame(width: diameter * 1.8, height: diameter * 1.8)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// 0…1 progress of ring `ring` (three rings, evenly staggered over a 2.4 s cycle).
    nonisolated static func phase(_ t: TimeInterval, ring: Int) -> Double {
        let cycle = 2.4
        let shifted = t / cycle + Double(ring) / 3
        return shifted - shifted.rounded(.down)
    }
}

struct CallStatusText: View {
    let session: CallManager.Session

    var body: some View {
        switch session.phase {
        case .outgoingRinging:
            // Live ring time, counted from when the call was placed — same
            // TimelineView pattern as the active-call duration below.
            TimelineView(.periodic(from: session.record.createdAt, by: 1)) { context in
                Text("Ringing… \(CallCopy.duration(ms: Int(context.date.timeIntervalSince(session.record.createdAt) * 1000)))")
                    .monospacedDigit()
            }
        case .incomingRinging:
            Text(session.record.mediaKind == .video ? "Incoming video call" : "Incoming voice call")
        case .connecting:
            Text("Connecting…")
        case .reconnecting:
            Text("Reconnecting…")
        case .ended(let label):
            Text(label)
        case .active:
            if let start = session.connectedAt {
                // Only this label re-renders each second.
                TimelineView(.periodic(from: start, by: 1)) { context in
                    Text(CallCopy.duration(ms: Int(context.date.timeIntervalSince(start) * 1000)))
                        .monospacedDigit()
                }
            } else {
                Text("Connected")
            }
        }
    }
}

struct CallControlButton: View {
    enum Style: Equatable {
        case toggle(Bool)
        case destructive
        case accept
    }

    let symbol: String
    let title: String
    let style: Style
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button {
            HapticEngine.shared.play(.selection)
            action()
        } label: {
            VStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(foreground)
                    .frame(width: 66, height: 66)
                    .background { background }
                    .contentTransition(.symbolEffect(.replace))
                    // C2 V4: the glyph bounces as the toggle flips.
                    .symbolEffect(.bounce, value: reduceMotion ? false : isOn)
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.85))
            }
        }
        .buttonStyle(CallPressStyle())
        // C2 V4: the glass→white flip morphs instead of snapping.
        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: style)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var isOn: Bool { if case .toggle(true) = style { return true } else { return false } }

    private var foreground: Color {
        switch style {
        case .toggle(let on): on ? .black : .white
        case .destructive, .accept: .white
        }
    }

    @ViewBuilder
    private var background: some View {
        switch style {
        case .toggle(let on):
            // Round 12: off = Liquid Glass, on = solid white (black glyph).
            // C2 V4: crossfade the two backgrounds on the toggle flip.
            if on { Circle().fill(.white).transition(.opacity) } else { Color.clear.modulaGlass(in: Circle(), interactive: false).transition(.opacity) }
        case .destructive:
            Circle().fill(Color.red)
        case .accept:
            Circle().fill(Color.green)
        }
    }
}

/// Quick, linear press feedback: no spring overshoot.
struct CallPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.93 : 1)
            .opacity(configuration.isPressed ? 0.85 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

// MARK: - In-app Picture in Picture

/// The minimised video call as a small floating window, so the user can keep
/// browsing Modula while the call continues. Drag to move it, tap it to go back
/// to the full call. The buttons mute, pop the video out to system Picture in
/// Picture, or end the call. Voice calls keep the pill instead.
struct CallFloatingVideoWindow: View {
    let session: CallManager.Session
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Centre of the window; persisted on the PiP controller so it survives
    /// minimise / expand cycles. Nil until first placed (bottom-trailing).
    @State private var center: CGPoint?
    @State private var dragOffset: CGSize = .zero
    private var calls: CallManager { CallManager.shared }
    private var media: CallMediaEngine? { calls.media }
    private var record: CallRecord { session.record }
    /// C2 V7: true while the floating window is being dragged (drives the lift).
    private var draggingWindow: Bool { dragOffset != .zero }

    static let size = CGSize(width: 180, height: 240)
    /// The tab bar is ~76pt; the window sits 20pt above it.
    static let bottomClearance: CGFloat = 96
    static let margin: CGFloat = 14

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                if let remote = media?.remoteVideoTrack {
                    CallVideoView(track: remote, mirrored: false)
                } else {
                    Color.black
                }
                // Drag / tap area. The video view itself takes no touches, so a
                // clear layer carries the gesture; the buttons sit above it and
                // take their own taps.
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(dragGesture(in: proxy))
                if record.mediaKind == .video, let local = media?.localVideoTrack, media?.isCameraOn == true {
                    CallVideoView(track: local, mirrored: media?.isFrontCamera ?? true)
                        .frame(width: 56, height: 76)
                        .modifier(CallFlipCameraEffect(isFront: media?.isFrontCamera ?? true))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.white.opacity(0.25)))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .padding(8)
                }
                VStack(spacing: 6) {
                    Spacer()
                    Text(record.other.name)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                    CallStatusText(session: session)
                        .font(.caption2)
                    // Find 292A: three 44pt targets plus 8pt and 16pt gaps is
                    // 156pt inside the 160pt padded window, so nothing overlaps,
                    // Pop out stays, and End keeps the wider gap.
                    HStack(spacing: 8) {
                        windowButton(symbol: media?.isMuted == true ? "mic.slash.fill" : "mic.fill",
                                     label: media?.isMuted == true ? "Unmute" : "Mute") {
                            calls.toggleMute()
                        }
                        windowButton(symbol: "pip.enter", label: "Pop out to Picture in Picture") {
                            CallPiPController.shared.startSystemPiP()
                        }
                        .disabled(!CallPiPController.shared.canStartSystemPiP)
                        windowButton(symbol: "phone.down.fill", label: "End call", destructive: true) {
                            calls.hangUp()
                        }
                        .padding(.leading, 8)
                    }
                }
                .foregroundStyle(.white)
                .padding(10)
                .background {
                    LinearGradient(colors: [.clear, .black.opacity(0.65)], startPoint: .top, endPoint: .bottom)
                }
            }
            .frame(width: Self.size.width, height: Self.size.height)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(.white.opacity(0.2)))
            // C2 V7: the window lifts while it is dragged, then settles on snap.
            .scaleEffect(draggingWindow && !reduceMotion ? 1.04 : 1)
            .shadow(color: .black.opacity(draggingWindow && !reduceMotion ? 0.55 : 0.4),
                    radius: draggingWindow && !reduceMotion ? 22 : 16,
                    y: draggingWindow && !reduceMotion ? 12 : 8)
            .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: draggingWindow)
            .position(windowCenter(in: proxy))
        }
        .onAppear {
            if center == nil { center = CallPiPController.shared.floatingWindowCenter }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Video call with \(record.other.name), minimised. Tap to return to the call.")
    }

    private func windowButton(symbol: String, label: String, destructive: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background { if destructive { Circle().fill(Color.red) } else { Color.clear.modulaGlass(in: Circle(), interactive: false) } }
                // Find 292A: the visible disc stays 34pt; the target is 44pt.
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(CallPressStyle())
        .accessibilityLabel(label)
    }

    private func defaultCenter(in proxy: GeometryProxy) -> CGPoint {
        let size = proxy.size
        let safe = proxy.safeAreaInsets
        return CGPoint(
            x: size.width - safe.trailing - Self.margin - Self.size.width / 2,
            y: size.height - safe.bottom - Self.bottomClearance - Self.size.height / 2
        )
    }

    private func clamped(_ point: CGPoint, in proxy: GeometryProxy) -> CGPoint {
        let size = proxy.size
        let safe = proxy.safeAreaInsets
        let halfW = Self.size.width / 2
        let halfH = Self.size.height / 2
        let x = min(max(point.x, safe.leading + Self.margin + halfW),
                    size.width - safe.trailing - Self.margin - halfW)
        let y = min(max(point.y, safe.top + Self.margin + halfH),
                    size.height - safe.bottom - Self.margin - halfH)
        return CGPoint(x: x, y: y)
    }

    private func windowCenter(in proxy: GeometryProxy) -> CGPoint {
        let base = center ?? defaultCenter(in: proxy)
        let moved = CGPoint(x: base.x + dragOffset.width, y: base.y + dragOffset.height)
        return clamped(moved, in: proxy)
    }

    /// A drag moves the window; a tap (no real movement) returns to the full call.
    private func dragGesture(in proxy: GeometryProxy) -> some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { value in dragOffset = value.translation }
            .onEnded { value in
                let tapped = abs(value.translation.width) < 8 && abs(value.translation.height) < 8
                if tapped {
                    dragOffset = .zero
                    calls.isMinimized = false
                    return
                }
                let base = center ?? defaultCenter(in: proxy)
                let next = clamped(CGPoint(x: base.x + value.translation.width,
                                           y: base.y + value.translation.height), in: proxy)
                let apply = {
                    center = next
                    dragOffset = .zero
                    CallPiPController.shared.floatingWindowCenter = next
                }
                if reduceMotion { apply() } else { withAnimation(.smooth(duration: 0.22)) { apply() } }
            }
    }
}

/// The system audio-route picker (speaker, earpiece, Bluetooth, AirPlay) as a
/// SwiftUI view. The system owns the list, so it can never show a route that
/// isn't really there.
struct CallAudioRoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let view = AVRoutePickerView()
        view.prioritizesVideoDevices = false
        view.activeTintColor = .white
        view.tintColor = .white
        return view
    }

    func updateUIView(_ view: AVRoutePickerView, context: Context) {}
}

// MARK: - Video

/// Metal renderer for one WebRTC track. The coordinator keeps the renderer attached to exactly
/// one track and detaches it on teardown, so no frames are pushed to a dead view.
struct CallVideoView: UIViewRepresentable {
    let track: RTCVideoTrack?
    var mirrored = false

    func makeUIView(context: Context) -> RTCMTLVideoView {
        let view = RTCMTLVideoView(frame: .zero)
        view.videoContentMode = .scaleAspectFill
        view.clipsToBounds = true
        view.isUserInteractionEnabled = false
        view.transform = mirrored ? CGAffineTransform(scaleX: -1, y: 1) : .identity
        context.coordinator.attach(track, to: view)
        return view
    }

    func updateUIView(_ view: RTCMTLVideoView, context: Context) {
        view.transform = mirrored ? CGAffineTransform(scaleX: -1, y: 1) : .identity
        context.coordinator.attach(track, to: view)
    }

    static func dismantleUIView(_ view: RTCMTLVideoView, coordinator: Coordinator) {
        coordinator.attach(nil, to: view)
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor
    final class Coordinator {
        private var track: RTCVideoTrack?

        func attach(_ next: RTCVideoTrack?, to view: RTCMTLVideoView) {
            guard next !== track else { return }
            track?.remove(view)
            track = next
            next?.add(view)
        }
    }
}

// MARK: - Chat integration

/// Voice and video buttons for a 1:1 chat header. Rendered only when the server reports calls
/// enabled for this build's protocol; otherwise nothing is drawn (no disabled placeholder).
struct CallHeaderButtons: View {
    /// Round 60: one cell size for every glyph in the chat header's glass group.
    static let cell: CGFloat = ModulaHeaderActionGroup.cell
    let conversationID: String
    /// When false, only the voice-call button is shown (video lives in the thread overflow).
    var showsVideo = true
    private var calls: CallManager { CallManager.shared }

    var body: some View {
        // Always visible in 1:1 chats; disabled ("coming soon") until the server turns calls on.
        // Icons sit inside the chat header's shared glass capsule (no per-button glass).
        HStack(spacing: 0) {
            button(symbol: "phone", label: "Call", kind: .audio)
            if showsVideo {
                headerGlyphDivider
                button(symbol: "video", label: "Video Call", kind: .video)
            }
        }
    }

    private var headerGlyphDivider: some View {
        ModulaHeaderActionDivider()
    }

    private func button(symbol: String, label: String, kind: CallMediaKind) -> some View {
        Button {
            HapticEngine.shared.play(.selection)
            Task { await calls.startCall(conversationID: conversationID, mediaKind: kind) }
        } label: {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(Color.primary)
                .frame(width: Self.cell, height: Self.cell)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(calls.session != nil || !calls.capabilities.allows(kind))
        .opacity(calls.capabilities.allows(kind) ? 1 : 0.35)
        .accessibilityLabel(label)
        .accessibilityHint(calls.capabilities.allows(kind) ? "" : "Calling is coming soon")
        .accessibilityIdentifier("messages.conversation.call.\(kind.rawValue)")
    }
}

/// A call in the chat timeline ("Video call · 4:12", "Missed voice call").
struct CallHistoryRow: View {
    let record: CallRecord
    let canCallBack: Bool
    let onCallBack: (CallMediaKind) -> Void

    var body: some View {
        // Round 60: one compact line for every call event (missed, cancelled, answered):
        // glyph, title · time, then an optional call-back glyph inside the same capsule.
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.caption.weight(.semibold))
                // C2 V1: missed calls get the red treatment, like Phone.
                .foregroundStyle(CallCopy.isMissed(record) ? .red : .secondary)
                .frame(width: 16)
            Text(CallCopy.historyTitle(record))
                .font(.caption.weight(CallCopy.isMissed(record) ? .bold : .semibold))
                .foregroundStyle(Color.primary)
                .fixedSize(horizontal: false, vertical: true)
            Text("·").font(.caption).foregroundStyle(.tertiary).accessibilityHidden(true)
            Text(record.createdAt, style: .time)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            if canCallBack {
                Button {
                    onCallBack(record.mediaKind)
                } label: {
                    Image(systemName: record.mediaKind == .video ? "video.fill" : "phone.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.primary)
                        .frame(width: 28, height: 28)
                        .contentShape(Circle())
                }
                .buttonStyle(CallPressStyle())
                .padding(.leading, 2)
                .accessibilityLabel(record.mediaKind == .video ? "Video call back" : "Call back")
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, canCallBack ? 4 : 12)
        .padding(.vertical, canCallBack ? 2 : 6)
        .modulaGlass(in: Capsule(), interactive: false)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("messages.call.\(record.id)")
    }

    private var symbol: String {
        if record.mediaKind == .video { return "video.fill" }
        if CallCopy.isMissed(record) { return "phone.arrow.down.left" }
        return record.direction == .outgoing ? "phone.arrow.up.right" : "phone.arrow.down.left"
    }
}

// MARK: - Calls tab (Messages › Calls): Favourites / Recents / Contacts / Keypad

/// Phone-style calling inside Messaging. Placing a call is gated on the server's `calls`
/// capability (a "Calling is coming soon" toast otherwise); everything else — favourites,
/// hidden recents, recent dials, contacts — works locally. Modula call IDs are app IDs, not
/// phone numbers.
struct CallsHomeView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    enum Tab: String, CaseIterable, Identifiable {
        case favourites, recents, contacts, keypad
        var id: String { rawValue }
        var title: String {
            switch self {
            case .favourites: "Favourites"
            case .recents: "Recents"
            case .contacts: "Contacts"
            case .keypad: "Keypad"
            }
        }
        var symbol: String {
            switch self {
            case .favourites: "star.fill"
            case .recents: "clock.fill"
            case .contacts: "person.crop.circle.fill"
            case .keypad: "circle.grid.3x3.fill"
            }
        }
    }

    @Environment(AppEnvironment.self) private var app
    @AppStorage("calls.tab") private var tabRaw = Tab.recents.rawValue
    /// Round 59: the Voice hub picks the tab itself (Recents is Voice's home); nil reads the stored tab.
    private let forcedTab: Tab?
    /// Hub pages only: draw the shared header action group (people, +,
    /// overflow) in the trailing toolbar, like every other hub page.
    /// The Contacts and Keypad tabs draw theirs themselves (below).
    private let showsHeaderActions: Bool
    /// The Communications hub this view lives in (nil outside the hub).
    @Environment(CommunicationDockState.self) private var hub: CommunicationDockState?
    private var tab: Tab { forcedTab ?? Tab(rawValue: tabRaw) ?? .recents }

    init(forcedTab: Tab? = nil, showsHeaderActions: Bool = false) {
        self.forcedTab = forcedTab
        self.showsHeaderActions = showsHeaderActions
    }

    var body: some View {
        VStack(spacing: 0) {
            // Keypad is full-screen like Phone: no section picker, no title (back stays in the bar).
            // Keypad and Contacts are full-height like Phone: no section bar (back stays in the bar).
            if tab == .favourites || tab == .recents {
                if !app.calls.capabilities.canCall {
                    CallsComingSoonCard().padding(.horizontal, ModulaLayout.contentInset).padding(.bottom, 6)
                    if tab == .favourites {
                        ConnectPromoCard().padding(.horizontal, ModulaLayout.contentInset).padding(.bottom, 6)
                    }
                }
            }
            Group {
                switch tab {
                case .favourites: CallsFavouritesList()
                case .recents: CallsRecentsList()
                case .contacts: CallsContactsList()
                case .keypad: CallsKeypad(showsHeaderActions: showsHeaderActions)
                }
            }
            // C2 V3: tab content morphs instead of snapping (no .id(tab): that
            // would reset list scroll state).
            .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.98)))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // Lists run to the bottom edge and scroll under the floating switcher; this keeps
            // the last rows reachable above it.
            .contentMargins(.bottom, Self.barClearance, for: .scrollContent)
        }
        // t232u: the glass pill floats straight over content: no band, no blur behind it.
        .modifier(CallsScrollEdges())
        // Round 59: every tab has its title (Keypad was blank), inline like the rest of the hub.
        .navigationTitle(tab.title)
        .navigationBarTitleDisplayMode(.inline)
        .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: tab)
        .task {
            await app.messaging.probeCapabilities()
            await app.messaging.loadInboxIfNeeded()
            await CallsDirectory.loadGraph(app)
        }
        // The shared header group for the list tabs. Contacts and Keypad
        // render their own (the Keypad's carries its options as extras),
        // so exactly one group shows per tab.
        .toolbar {
            if showsHeaderActions, let hub, tab == .recents || tab == .favourites {
                ToolbarItem(placement: .topBarTrailing) {
                    CommunicationHeaderActions(dockState: hub)
                }
            }
        }
        // Group element (see CommunicationDock): without this, this identifier
        // replaces the identifiers of the content inside, and no otherElements
        // entry exists for the calls screen.
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("calls.home")
    }

    /// Room the floating switcher takes above the home indicator (pill + its bottom padding).
    static let barClearance: CGFloat = 76

}

struct CallsComingSoonCard: View {
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "phone.badge.waveform")
                .font(.title3.weight(.semibold))
                .frame(width: 40, height: 40)
                .background(Circle().fill(Color.primary.opacity(0.08)))
            VStack(alignment: .leading, spacing: 2) {
                Text("Calling is coming soon").font(.subheadline.weight(.semibold))
                Text("Voice and video calls aren't switched on for your account yet.")
                    .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .modulaGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous), interactive: false)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("calls.comingSoon")
    }
}

// MARK: Directory (who you can call)

/// Someone in Calls › Contacts: your 1:1 chats merged with the people you follow / who follow you.
struct CallsContact: Identifiable, Hashable {
    let id: String
    let personID: String
    let handle: String
    let name: String
    let avatarURL: URL?
    var conversationID: String?
    var following = false
    var follower = false

    var mutual: Bool { following && follower }
    var participant: ConversationParticipant {
        ConversationParticipant(id: personID, handle: handle, displayName: name, avatarURL: avatarURL)
    }
    var initials: String { participant.initials }
    var sectionLetter: String {
        guard let first = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).first,
              first.isLetter, first.isASCII else { return "#" }
        return String(first).uppercased()
    }
    var profileLink: URL? { handle.isEmpty ? nil : ModulaShareLink.profile(handle) }
    var sharePayload: SharePayload? {
        handle.isEmpty ? nil : .profile(identity: handle, displayName: name, handle: handle, avatarURL: avatarURL)
    }
}

@MainActor
enum CallsDirectory {
    static func key(handle: String, id: String) -> String { handle.isEmpty ? id : handle.lowercased() }

    /// Follow graph for the Following / Followers / Mutuals chips (same lists as your profile).
    static func loadGraph(_ app: AppEnvironment) async {
        guard let handle = app.auth.account?.primaryHandle, !handle.isEmpty else { return }
        async let following: Void = app.profile.loadFollowingIfNeeded(.me, handle: handle)
        async let followers: Void = app.profile.loadFollowersIfNeeded(.me, handle: handle)
        _ = await (following, followers)
    }

    /// Speed: `all` merged chats + following + followers and ran a localized sort on every call; the keypad
    /// alone called it 3–4 times per keystroke. The merged list is now cached behind a cheap signature of its
    /// inputs (ids, names, avatars, hidden set), so repeat calls are a hash pass instead of a rebuild + sort.
    nonisolated(unsafe) private static var cache: (signature: Int, contacts: [CallsContact])?

    static func all(_ app: AppEnvironment) -> [CallsContact] {
        let session = app.profile.session(for: .me, handleHint: app.auth.account?.primaryHandle)
        var hasher = Hasher()
        for chat in app.messaging.conversations where chat.kind == .direct && chat.participants.count == 1 {
            let p = chat.participants[0]
            hasher.combine(chat.id); hasher.combine(p.id); hasher.combine(p.handle); hasher.combine(p.displayName); hasher.combine(p.avatarURL)
        }
        hasher.combine(-1)
        for profile in session.following.items { hasher.combine(profile.id); hasher.combine(profile.displayName); hasher.combine(profile.avatarURL) }
        hasher.combine(-2)
        for profile in session.followers.items { hasher.combine(profile.id); hasher.combine(profile.displayName); hasher.combine(profile.avatarURL) }
        hasher.combine(CallsLocalStore.shared.hiddenContacts)
        let signature = hasher.finalize()
        if let cache, cache.signature == signature {
            ModulaSignpost.event("CallsDirectoryCacheHit")
            return cache.contacts
        }
        let contacts = ModulaSignpost.measure("CallsDirectoryBuild") { build(app, session: session) }
        cache = (signature, contacts)
        return contacts
    }

    private static func build(_ app: AppEnvironment, session: ProfileSessionState) -> [CallsContact] {
        var byKey: [String: CallsContact] = [:]
        for chat in app.messaging.conversations where chat.kind == .direct && chat.participants.count == 1 {
            let p = chat.participants[0]
            let k = key(handle: p.handle, id: p.id)
            byKey[k] = CallsContact(id: k, personID: p.id, handle: p.handle, name: p.displayName.isEmpty ? "@\(p.handle)" : p.displayName,
                                    avatarURL: p.avatarURL, conversationID: chat.id)
        }
        let lists: [([ModulaProfile], Bool)] = [(session.following.items, true), (session.followers.items, false)]
        for (profiles, isFollowing) in lists {
            for profile in profiles {
                let k = key(handle: profile.handle, id: profile.id)
                var contact = byKey[k] ?? CallsContact(id: k, personID: profile.id, handle: profile.handle,
                                                       name: profile.displayName.isEmpty ? "@\(profile.handle)" : profile.displayName,
                                                       avatarURL: profile.avatarURL)
                if isFollowing { contact.following = true } else { contact.follower = true }
                byKey[k] = contact
            }
        }
        let hidden = CallsLocalStore.shared.hiddenContacts
        return byKey.values.filter { !hidden.contains($0.id) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    static func contact(forConversation id: String, app: AppEnvironment) -> CallsContact? {
        all(app).first { $0.conversationID == id }
    }
}

/// Device-only Calls state: recent dials, default call type per favourite, hidden contacts.
@MainActor @Observable
final class CallsLocalStore {
    static let shared = CallsLocalStore()
    @ObservationIgnored private let defaults = UserDefaults.standard
    private(set) var recentDials: [String]
    private(set) var hiddenContacts: Set<String>
    private var favouriteKinds: [String: String]

    private init() {
        recentDials = UserDefaults.standard.stringArray(forKey: "calls.recentDials.v1") ?? []
        hiddenContacts = Set(UserDefaults.standard.stringArray(forKey: "calls.contacts.hidden.v1") ?? [])
        favouriteKinds = (UserDefaults.standard.dictionary(forKey: "calls.favourites.kind.v1") as? [String: String]) ?? [:]
    }

    func noteDial(_ entry: String) {
        let value = entry.trimmingCharacters(in: .whitespaces)
        guard !value.isEmpty else { return }
        recentDials.removeAll { $0 == value }
        recentDials.insert(value, at: 0)
        recentDials = Array(recentDials.prefix(8))
        defaults.set(recentDials, forKey: "calls.recentDials.v1")
    }

    func clearDials() {
        recentDials = []
        defaults.removeObject(forKey: "calls.recentDials.v1")
    }

    func hide(_ contactID: String) {
        hiddenContacts.insert(contactID)
        defaults.set(Array(hiddenContacts), forKey: "calls.contacts.hidden.v1")
    }

    func defaultKind(_ conversationID: String) -> CallMediaKind {
        favouriteKinds[conversationID] == CallMediaKind.video.rawValue ? .video : .audio
    }

    func setDefaultKind(_ kind: CallMediaKind, for conversationID: String) {
        favouriteKinds[conversationID] = kind.rawValue
        defaults.set(favouriteKinds, forKey: "calls.favourites.kind.v1")
    }
}

/// Shared call actions for the Calls screens (never starts anything when calls are off).
@MainActor
enum CallsActions {
    static func comingSoon(_ app: AppEnvironment) {
        app.navigation.flash("Calling is coming soon", symbol: "phone.badge.waveform")
    }

    static func call(_ conversationID: String, kind: CallMediaKind, app: AppEnvironment) {
        guard app.calls.canStartCall(kind) else { return comingSoon(app) }
        HapticEngine.shared.play(.selection)
        Task { await app.calls.startCall(conversationID: conversationID, mediaKind: kind) }
    }

    /// Calls need a 1:1 chat; for someone you haven't chatted with yet, open the starter chat.
    static func call(_ contact: CallsContact, kind: CallMediaKind, app: AppEnvironment) {
        if let id = contact.conversationID { return call(id, kind: kind, app: app) }
        guard app.calls.canStartCall(kind) else { return comingSoon(app) }
        app.navigation.flash("Say hi first, then you can call", symbol: "message")
        message(contact, app: app)
    }

    static func message(_ contact: CallsContact, app: AppEnvironment) {
        if let id = contact.conversationID {
            app.navigation.push(.messages(.conversation(id)))
        } else {
            app.navigation.push(.messages(.direct(contact.handle.isEmpty ? contact.personID : contact.handle)))
        }
    }

    static func profile(_ contact: CallsContact, app: AppEnvironment) {
        app.navigation.push(.profile(contact.handle.isEmpty ? contact.personID : contact.handle, .overview))
    }

    static func copyHandle(_ contact: CallsContact, app: AppEnvironment) {
        UIPasteboard.general.string = "@\(contact.handle)"
        app.navigation.flash("Handle copied", symbol: "doc.on.doc")
    }

    /// 1:1 chats with one other person (Favourites are keyed by these conversation ids).
    static func contacts(_ app: AppEnvironment) -> [(conversationID: String, person: ConversationParticipant)] {
        CallsDirectory.all(app).compactMap { c in c.conversationID.map { ($0, c.participant) } }
    }
}

/// Round glass voice/video button used in rows. Always looks normal; when calls are off the tap
/// shows the "coming soon" toast instead.
private struct CallRowButton: View {
    let kind: CallMediaKind
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: kind == .video ? "video" : "phone")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.primary.opacity(0.85))
                .frame(width: 32, height: 32)
                .modulaGlass(in: Circle(), interactive: true)
                .frame(width: 40, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(CallPressStyle())
        .accessibilityLabel(kind == .video ? "Video call" : "Voice call")
    }
}

// MARK: Recents

/// Consecutive calls with the same person, kind and outcome (same day) collapse into one row "(3)".
struct CallsRecentGroup: Identifiable, Hashable {
    /// Always non-empty: built only by `CallsRecentGrouping`, which starts each group with one record.
    var records: [CallRecord]
    var id: String { records.first?.id ?? "empty" }
    var latest: CallRecord { records[0] }
}

/// Round 44: Recents are split into Today / Yesterday / This Week / Earlier sections.
struct CallsRecentSection: Identifiable, Hashable {
    let title: String
    var groups: [CallsRecentGroup]
    var id: String { title }
}

enum CallsRecentGrouping {
    static func groups(_ records: [CallRecord], calendar: Calendar = .current) -> [CallsRecentGroup] {
        // Round 44 speed: one Calendar for the whole pass (Calendar.current builds a fresh value per access).
        var out: [CallsRecentGroup] = []
        for record in records {
            if let last = out.last?.latest,
               last.conversationID == record.conversationID, last.mediaKind == record.mediaKind,
               CallCopy.isMissed(last) == CallCopy.isMissed(record), last.direction == record.direction,
               calendar.isDate(last.createdAt, inSameDayAs: record.createdAt) {
                out[out.count - 1].records.append(record)
            } else {
                out.append(CallsRecentGroup(records: [record]))
            }
        }
        return out
    }

    static func sectionTitle(for date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "Today" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) { return "Yesterday" }
        if let weekAgo = calendar.date(byAdding: .day, value: -6, to: calendar.startOfDay(for: now)), date >= weekAgo { return "This Week" }
        return "Earlier"
    }

    /// Groups (newest first) bucketed into consecutive day sections, order kept.
    static func sections(_ groups: [CallsRecentGroup], now: Date = .now, calendar: Calendar = .current) -> [CallsRecentSection] {
        var out: [CallsRecentSection] = []
        for group in groups {
            let title = sectionTitle(for: group.latest.createdAt, now: now, calendar: calendar)
            if out.last?.title == title {
                out[out.count - 1].groups.append(group)
            } else {
                out.append(CallsRecentSection(title: title, groups: [group]))
            }
        }
        return out
    }
}

struct CallsRecentsList: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppEnvironment.self) private var app
    @State private var missedOnly = false
    /// Voice / video filter (nil = both), remembered across launches.
    @AppStorage("calls.recents.kind") private var kindFilterRaw = ""
    @State private var editing = false
    @State private var confirmClear = false
    /// Round 12: Call Details for one Recents row (all the calls it groups).
    @State private var callDetail: CallsRecentGroup?
    @State private var noteFor: CallRecord?
    @State private var noteText = ""
    private var notes: CallNotesStore { CallNotesStore.shared }

    var body: some View {
        let kindFilter = CallMediaKind(rawValue: kindFilterRaw)
        let items = app.calls.recents.filter { (!missedOnly || CallCopy.isMissed($0)) && (kindFilter == nil || $0.mediaKind == kindFilter) }
        let groups = CallsRecentGrouping.groups(items)
        let missedCount = CallCopy.recentMissedCount(app.calls.recents)
        // Only the All / Missed filter row stays pinned; the stats card and the
        // Frequent strip scroll away with the list (as its first rows), which
        // frees their whole height for call rows once you scroll. The pinned row
        // carries the canonical progressive blur, so rows dissolve under it.
        VStack(spacing: 2) {
            HStack(spacing: 10) {
                ModulaSegmentedControl("Recents filter", selection: $missedOnly,
                                       segments: [(false, "All"), (true, CallCopy.missedSegmentTitle(count: missedCount))], identifier: { $0 ? "calls.recents.missed" : "calls.recents.all" })
                if !app.calls.recents.isEmpty {
                    Menu {
                        Picker("Call type", selection: Binding(get: { kindFilterRaw }, set: { v in withAnimation(reduceMotion ? nil : .snappy) { kindFilterRaw = v } })) {
                            Label("Voice and video", systemImage: "phone.and.waveform").tag("")
                            Label("Voice", systemImage: "phone.fill").tag(CallMediaKind.audio.rawValue)
                            Label("Video", systemImage: "video.fill").tag(CallMediaKind.video.rawValue)
                        }
                    } label: {
                        Image(systemName: kindFilter == .video ? "video.fill" : (kindFilter == .audio ? "phone.fill" : "line.3.horizontal.decrease"))
                            .font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                            .contentTransition(.symbolEffect(.replace))
                            .frame(width: 36, height: 36)
                    }
                    .modulaGlass(in: Circle(), interactive: true)
                    .accessibilityLabel("Call type filter")
                    .accessibilityValue(kindFilter == .video ? "Video" : (kindFilter == .audio ? "Voice" : "Voice and video"))
                    .accessibilityIdentifier("calls.recents.kind")
                    Button(editing ? "Done" : "Edit") { withAnimation(reduceMotion ? nil : .snappy) { editing.toggle() } }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 14).frame(minHeight: 36)
                        .modulaGlass(in: Capsule(), interactive: true)
                        .accessibilityIdentifier("calls.recents.edit")
                }
            }
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.bottom, 4)
            .background { ModulaEdgeBlurBarBackdrop(edge: .top) }
            .zIndex(1)
            if editing {
                Button("Clear All Recents") { confirmClear = true }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, minHeight: 40)
                    .modulaGlass(in: Capsule(), interactive: true)
                    .padding(.horizontal, ModulaLayout.contentInset)
                    .transition(.opacity)
            }
            if let recentsError = app.calls.recentsError, !app.calls.recents.isEmpty {
                HStack(spacing: 10) {
                    Text(recentsError).font(.footnote).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button("Try again") { Task { await app.calls.loadRecents() } }
                        .font(.footnote.weight(.semibold)).frame(minHeight: 44)
                        .accessibilityIdentifier("calls.recents.retry")
                }
                .padding(.horizontal, ModulaLayout.contentInset)
            }
            if groups.isEmpty, app.calls.recents.isEmpty, let recentsError = app.calls.recentsError {
                ModulaEmptyState(
                    title: "Recents could not load",
                    message: recentsError,
                    symbol: "exclamationmark.arrow.triangle.2.circlepath",
                    primaryTitle: "Try again",
                    primaryAction: { Task { await app.calls.loadRecents() } },
                    primaryIdentifier: "calls.recents.retry"
                )
                .frame(maxHeight: .infinity)
            } else if groups.isEmpty {
                ModulaEmptyState(
                    title: (app.calls.recentsLoading || (app.calls.capabilities.enabled && !app.calls.recentsLoaded && app.calls.recents.isEmpty)) ? "Loading…" : (missedOnly ? "No missed calls" : (kindFilter == .video ? "No video calls" : (kindFilter == .audio ? "No voice calls" : "No recent calls"))),
                    message: app.calls.capabilities.enabled ? "Your voice and video calls show up here." : "Calls you make and receive will show up here once calling is on.",
                    symbol: "clock"
                )
                .frame(maxHeight: .infinity)
            } else {
                List {
                    if !editing, !app.calls.recents.isEmpty {
                        CallsStatsCard(records: app.calls.recents)
                            .modulaAppear()
                            .recentsSummaryRow()
                        // Round 24: the people you call most, one tap to call again.
                        CallsFrequentStrip(records: app.calls.recents)
                            .recentsSummaryRow()
                    }
                    ForEach(CallsRecentGrouping.sections(groups)) { section in
                    Section {
                    ForEach(section.groups) { group in
                        row(group)
                            .listRowBackground(Color.clear)
                            .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                Button("Delete", systemImage: "trash", role: .destructive) { hide(group) }
                                .tint(ModulaSwipeTint.red.color)
                            }
                            .swipeActions(edge: .leading) {
                                // Round 12: missed / unanswered calls get Call Back first.
                                if CallDetailCopy.needsCallBack(group.latest) {
                                    Button("Call Back", systemImage: group.latest.mediaKind == .video ? "video.fill" : "phone.fill") {
                                        CallsActions.call(group.latest.conversationID, kind: group.latest.mediaKind, app: app)
                                    }
                                    .tint(ModulaSwipeTint.green.color)
                                }
                                Button("Note", systemImage: "note.text") { editNote(group.latest) }
                                    .tint(ModulaSwipeTint.neutral.color)
                            }
                            .contextMenu {
                                Button("Call Details", systemImage: "info.circle") { callDetail = group }
                                Button(notes.note(for: group.latest.id) == nil ? "Add Note" : "Edit Note", systemImage: "note.text") { editNote(group.latest) }
                                Button("Voice Call", systemImage: "phone") { CallsActions.call(group.latest.conversationID, kind: .audio, app: app) }
                                Button("Video Call", systemImage: "video") { CallsActions.call(group.latest.conversationID, kind: .video, app: app) }
                                Button("Message", systemImage: "message") { app.navigation.push(.messages(.conversation(group.latest.conversationID))) }
                                Button("Delete", systemImage: "trash", role: .destructive) { hide(group) }
                            }
                    }
                    .onDelete { offsets in for i in offsets { hide(section.groups[i]) } }
                    } header: {
                        Text(section.title)
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .textCase(nil)
                            .listRowInsets(EdgeInsets(top: 4, leading: ModulaLayout.contentInset, bottom: 2, trailing: ModulaLayout.contentInset))
                            .accessibilityAddTraits(.isHeader)
                    }
                    }
                }
                .listStyle(.plain)
                .listSectionSpacing(2)
                .scrollContentBackground(.hidden)
                .modulaCustomScrollEdge(.top)
                // Pull-to-refresh lives on the List: on the outer VStack it
                // leaked into the Frequent strip's horizontal ScrollView
                // and made the strip vertically pullable.
                .modulaRefreshable { await app.calls.loadRecents() }
                .environment(\.editMode, .constant(editing ? .active : .inactive))
                // C2 V2: All↔Missed and voice/video filtering morph the list.
                .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: missedOnly)
                .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: kindFilterRaw)
            }
        }
        .task(id: app.calls.capabilities.enabled) { await app.calls.loadRecents() }
        .confirmationDialog("Clear all recents on this iPhone?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear All Recents", role: .destructive) {
                withAnimation(reduceMotion ? nil : .snappy) {
                    app.calls.hideRecents(app.calls.recents.map(\.id))
                    editing = false
                }
            }
        }
        .sheet(item: $callDetail) { group in 
            Group {
                // Shared-sheet step 5.
                ModulaSheet(sizing: .form) {
                    CallDetailSheet(records: group.records, contact: contact(for: group.latest))
                }
            }
            .modulaSheetStyle()
        }
        .alert("Call Note", isPresented: Binding(get: { noteFor != nil }, set: { if !$0 { noteFor = nil } }), presenting: noteFor) { record in
            TextField("What was it about?", text: $noteText, axis: .vertical)
            Button("Save") {
                withAnimation(reduceMotion ? nil : .snappy) { notes.set(noteText, for: record.id) }
                HapticEngine.shared.play(.success)
            }
            if notes.note(for: record.id) != nil {
                Button("Remove Note", role: .destructive) { notes.set("", for: record.id) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { record in
            Text("Only you can see notes. Saved on this iPhone for your call with \(record.other.name).")
        }
    }

    private func editNote(_ record: CallRecord) {
        noteText = notes.note(for: record.id) ?? ""
        noteFor = record
    }

    private func hide(_ group: CallsRecentGroup) {
        withAnimation(reduceMotion ? nil : .snappy) { app.calls.hideRecents(group.records.map(\.id)) }
    }

    private func row(_ group: CallsRecentGroup) -> some View {
        let record = group.latest
        let missed = CallCopy.isMissed(record)
        let title = group.records.count > 1 ? "\(record.other.name) (\(group.records.count))" : record.other.name
        return HStack(spacing: 12) {
            Button { CallsActions.call(record.conversationID, kind: record.mediaKind, app: app) } label: {
                HStack(spacing: 12) {
                    ModulaAvatar(initials: record.other.initials, url: record.other.avatarURL, size: 40, name: record.other.name)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(title)
                            .font(.body.weight(missed ? .bold : .regular))
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                        Label(subtitle(record), systemImage: symbol(record))
                            .font(.footnote)
                            // C2 V1: missed calls get the red treatment, like Phone.
                            .foregroundStyle(missed ? .red : .secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        if let note = notes.note(for: record.id) {
                            Label(note, systemImage: "note.text")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityLabel("Note: \(note)")
                                .transition(.opacity.combined(with: .move(edge: .top)))
                        }
                    }
                    Spacer(minLength: 8)
                    Text(timeLabel(record.createdAt))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize()
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Calls back")
            // The iPhone convention, and the flow asked for: info is this call's details
            // (when, connected or not, call back, message); the contact card is inside it.
            Button { callDetail = group } label: {
                Image(systemName: "info.circle").font(.title3).foregroundStyle(.primary).frame(width: 36, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Call details for \(record.other.name)")
            .accessibilityIdentifier("calls.recent.details.\(record.id)")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("calls.recent.\(record.id)")
    }

    private func contact(for record: CallRecord) -> CallsContact {
        if let known = CallsDirectory.contact(forConversation: record.conversationID, app: app) { return known }
        let p = record.other
        return CallsContact(id: CallsDirectory.key(handle: p.handle, id: p.id), personID: p.id, handle: p.handle, name: p.name,
                            avatarURL: p.avatarURL, conversationID: record.conversationID)
    }

    private func timeLabel(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return date.formatted(date: .omitted, time: .shortened) }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        if let days = calendar.dateComponents([.day], from: date, to: .now).day, days < 7 {
            return date.formatted(.dateTime.weekday(.wide))
        }
        return date.formatted(date: .numeric, time: .omitted)
    }

    private func subtitle(_ record: CallRecord) -> String {
        let kind = record.mediaKind == .video ? "Video" : "Voice"
        if CallCopy.isMissed(record) { return "Missed \(kind.lowercased()) call" }
        let direction = record.direction == .outgoing ? "Outgoing" : "Incoming"
        if let ms = record.durationMs, ms > 0 { return "\(kind) · \(direction) · \(CallCopy.duration(ms: ms))" }
        return "\(kind) · \(direction)"
    }

    private func symbol(_ record: CallRecord) -> String {
        if record.mediaKind == .video { return "video" }
        if CallCopy.isMissed(record) { return "phone.down" }
        return record.direction == .outgoing ? "phone.arrow.up.right" : "phone.arrow.down.left"
    }
}

// MARK: Favourites

struct CallsFavouritesList: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppEnvironment.self) private var app
    @State private var picking = false
    @State private var editing = false
    private var local: CallsLocalStore { .shared }

    var body: some View {
        let contacts = CallsActions.contacts(app)
        let favourites = app.calls.favourites.compactMap { id in contacts.first { $0.conversationID == id } }
        // The `Edit` / `+ Add` bar floats over the grid / edit list (top safe-area
        // inset), with the canonical progressive blur behind it, so scrolled
        // favourite avatars dissolve under the bar instead of hard-cutting at it.
        Group {
            if favourites.isEmpty {
                VStack(spacing: 8) {
                    favouritesBar
                    ModulaEmptyState(title: "No favourites", message: "Add people you call often for one-tap calling.", symbol: "star")
                        .frame(maxHeight: .infinity)
                }
            } else if editing {
                // Reorder / remove, and choose voice or video per favourite.
                List {
                    ForEach(favourites, id: \.conversationID) { item in
                        editRow(item.conversationID, person: item.person).listRowBackground(Color.clear)
                    }
                    .onMove { app.calls.moveFavourites(fromOffsets: $0, toOffset: $1) }
                    .onDelete { offsets in for i in offsets { app.calls.toggleFavourite(favourites[i].conversationID) } }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .environment(\.editMode, .constant(.active))
                .modulaCustomScrollEdge(.top)
                .safeAreaInset(edge: .top, spacing: 0) { favouritesBar }
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 14)], spacing: 18) {
                        ForEach(favourites, id: \.conversationID) { item in tile(item.conversationID, person: item.person) }
                    }
                    .padding(.horizontal, ModulaLayout.contentInset)
                    .padding(.top, 6)
                }
                .modulaCustomScrollEdge(.top)
                .safeAreaInset(edge: .top, spacing: 0) { favouritesBar }
            }
        }
        .sheet(isPresented: $picking) {
            Group {
                // Shared-sheet step 5.
                ModulaSheet(sizing: .form) {
                    picker(contacts)
                }
            }
            .modulaSheetStyle()
        }
    }

    /// `Edit` (left) and `+ Add` (right), over the canonical bar backdrop blur.
    private var favouritesBar: some View {
        let contacts = CallsActions.contacts(app)
        let favourites = app.calls.favourites.compactMap { id in contacts.first { $0.conversationID == id } }
        return HStack(spacing: 10) {
                if !favourites.isEmpty {
                    Button(editing ? "Done" : "Edit") { withAnimation(reduceMotion ? nil : .snappy) { editing.toggle() } }
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                        .padding(.horizontal, 14).frame(minHeight: 36)
                        .modulaGlass(in: Capsule(), interactive: true)
                        .accessibilityIdentifier("calls.favourites.edit")
                }
                Spacer()
                Button { picking = true } label: {
                    Label("Add", systemImage: "plus").font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                        .padding(.horizontal, 14).frame(minHeight: 36)
                }
                .buttonStyle(.plain)
                .modulaGlass(in: Capsule(), interactive: true)
                .accessibilityIdentifier("calls.favourites.add")
            }
            .padding(.horizontal, ModulaLayout.contentInset)
        .padding(.top, 4)
        .padding(.bottom, 8)
        .background { ModulaEdgeBlurBarBackdrop(edge: .top) }
    }

    private func editRow(_ conversationID: String, person: ConversationParticipant) -> some View {
        let kind = local.defaultKind(conversationID)
        return HStack(spacing: 12) {
            ModulaAvatar(initials: person.initials, url: person.avatarURL, size: 40, name: person.displayName)
            Text(person.displayName).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button {
                local.setDefaultKind(kind == .video ? .audio : .video, for: conversationID)
                HapticEngine.shared.play(.selection)
            } label: {
                Image(systemName: kind == .video ? "video.fill" : "phone.fill")
                    .foregroundStyle(.primary).frame(width: 36, height: 36)
                    .modulaGlass(in: Circle(), interactive: true)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(kind == .video ? "Default: video. Tap for voice" : "Default: voice. Tap for video")
        }
    }

    private func picker(_ contacts: [(conversationID: String, person: ConversationParticipant)]) -> some View {
        NavigationStack {
            List(contacts, id: \.conversationID) { item in
                Button {
                    app.calls.toggleFavourite(item.conversationID)
                    HapticEngine.shared.play(.selection)
                } label: {
                    HStack(spacing: 12) {
                        ModulaAvatar(initials: item.person.initials, url: item.person.avatarURL, size: 36, name: item.person.displayName)
                        Text(item.person.displayName).foregroundStyle(.primary)
                        Spacer()
                        Image(systemName: app.calls.isFavourite(item.conversationID) ? "star.fill" : "star")
                            .foregroundStyle(.primary)
                    }
                }
                .listRowBackground(Color.clear)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .navigationTitle("Add Favourites")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { MessagesDoneButton { picking = false } } }
        }
    }

    private func tile(_ conversationID: String, person: ConversationParticipant) -> some View {
        let kind = local.defaultKind(conversationID)
        return Button { CallsActions.call(conversationID, kind: kind, app: app) } label: {
            VStack(spacing: 6) {
                ModulaAvatar(initials: person.initials, url: person.avatarURL, size: 76, name: person.displayName)
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: kind == .video ? "video.fill" : "phone.fill")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(Color.modulaOnPrimary)
                            .frame(width: 24, height: 24)
                            .background(Circle().fill(Color.modulaPrimaryFill))
                    }
                Text(person.displayName)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(ModulaPressStyle(scale: 0.94, haptic: nil))
        .contextMenu {
            Button("Voice Call", systemImage: "phone") { CallsActions.call(conversationID, kind: .audio, app: app) }
            Button("Video Call", systemImage: "video") { CallsActions.call(conversationID, kind: .video, app: app) }
            Button("Message", systemImage: "message") { app.navigation.push(.messages(.conversation(conversationID))) }
            Button(kind == .video ? "Default: Voice" : "Default: Video", systemImage: "arrow.triangle.2.circlepath") {
                local.setDefaultKind(kind == .video ? .audio : .video, for: conversationID)
            }
            Button("Remove from Favourites", systemImage: "star.slash", role: .destructive) { app.calls.toggleFavourite(conversationID) }
        }
        .accessibilityLabel(person.displayName)
        .accessibilityHint(kind == .video ? "Starts a video call" : "Starts a voice call")
    }
}

// MARK: Contacts

struct CallsPersonRow: View {
    let contact: CallsContact
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        HStack(spacing: 12) {
            ModulaAvatar(initials: contact.initials, url: contact.avatarURL, size: 40, name: contact.name)
            VStack(alignment: .leading, spacing: 1) {
                Text(contact.name).font(.body).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
                if !contact.handle.isEmpty {
                    Text("@\(contact.handle)").font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                if let detail = extraLine {
                    Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            CallRowButton(kind: .audio) { CallsActions.call(contact, kind: .audio, app: app) }
            CallRowButton(kind: .video) { CallsActions.call(contact, kind: .video, app: app) }
        }
        .contentShape(Rectangle())
        .contextMenu { CallsContactMenu(contact: contact) }
        .accessibilityElement(children: .contain)
    }

    private var extraLine: String? {
        let store = CallsPersonalStore.shared
        var parts: [String] = []
        if let days = store.upcomingBirthday(contact.id) {
            parts.append(days == 0 ? "Birthday today" : (days == 1 ? "Birthday tomorrow" : "Birthday in \(days) days"))
        }
        let labels = store.extras(contact.id).labels
        if !labels.isEmpty { parts.append(labels.joined(separator: ", ")) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// Long-press menu for a contact (rows, keypad suggestions).
struct CallsContactMenu: View {
    let contact: CallsContact
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        Button("Call", systemImage: "phone") { CallsActions.call(contact, kind: .audio, app: app) }
        Button("Video", systemImage: "video") { CallsActions.call(contact, kind: .video, app: app) }
        Button("Message", systemImage: "message") { CallsActions.message(contact, app: app) }
        if let id = contact.conversationID {
            Button(app.calls.isFavourite(id) ? "Remove from Favourites" : "Add to Favourites",
                   systemImage: app.calls.isFavourite(id) ? "star.slash" : "star") { app.calls.toggleFavourite(id) }
        }
        if !contact.handle.isEmpty {
            Button("Copy Handle", systemImage: "doc.on.doc") { CallsActions.copyHandle(contact, app: app) }
        }
        if let payload = contact.sharePayload {
            Button { app.navigation.presented = .universalShare(payload) } label: {
                Label("Share Contact", systemImage: "square.and.arrow.up")
            }
        }
        Button("View Identity", systemImage: "person.crop.circle") { CallsActions.profile(contact, app: app) }
    }
}

struct CallsContactsList: View {
    enum Filter: String, CaseIterable, Identifiable {
        case all, following, followers, mutuals, favourites
        var id: String { rawValue }
        var title: String {
            switch self {
            case .all: "All"
            case .following: "Following"
            case .followers: "Followers"
            case .mutuals: "Mutuals"
            case .favourites: "Favourites"
            }
        }
    }

    @Environment(AppEnvironment.self) private var app
    /// The Communications hub this list lives in (nil outside the hub).
    @Environment(CommunicationDockState.self) private var hub: CommunicationDockState?
    /// Hub page only: draw the shared header action group (people, +,
    /// overflow) in the trailing toolbar, like every other hub page.
    var showsHeaderActions: Bool = false
    @State private var query = ""
    /// Filter id: a `Filter` raw value or "label:<name>" for a contact label.
    @State private var filterID = Filter.all.rawValue
    @State private var detail: CallsContact?
    @State private var importing = false

    private func matches(_ c: CallsContact, _ needle: String) -> Bool {
        guard !needle.isEmpty else { return true }
        let handleNeedle = needle.hasPrefix("@") ? String(needle.dropFirst()) : needle
        return c.name.lowercased().contains(needle) || c.handle.lowercased().hasPrefix(handleNeedle)
    }

    private func passes(_ c: CallsContact) -> Bool {
        if filterID.hasPrefix("label:") {
            return CallsPersonalStore.shared.extras(c.id).labels.contains(String(filterID.dropFirst(6)))
        }
        switch Filter(rawValue: filterID) ?? .all {
        case .all: return true
        case .following: return c.following
        case .followers: return c.follower
        case .mutuals: return c.mutual
        case .favourites:
            guard let id = c.conversationID else { return false }
            return app.calls.isFavourite(id)
        }
    }

    private static func letterOrder(_ a: String, _ b: String) -> Bool {
        if a == "#" { return false }
        if b == "#" { return true }
        return a < b
    }

    var body: some View {
        let needle = query.trimmingCharacters(in: .whitespaces).lowercased()
        // Seed/test accounts from staging (e.g. "Block 14 Alpha Updated n73r") never belong in Contacts.
        let contacts = CallsDirectory.all(app).filter {
            passes($0) && matches($0, needle) && !ModulaFixtureFilter.isFixture(name: $0.name, handle: $0.handle)
        }
        let sections = Dictionary(grouping: contacts, by: \.sectionLetter)
        let letters = sections.keys.sorted(by: Self.letterOrder)
        let showsIndex = letters.count > 3 && needle.isEmpty
        let recent = needle.isEmpty && filterID == "all" ? CallsRecentlyCalledRow.people(app) : []
        ScrollViewReader { proxy in
            List {
                filterRail
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 8, trailing: 0))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                if !recent.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        sectionTitle("Recently called").padding(.horizontal, ModulaLayout.contentInset)
                        CallsRecentlyCalledRow(contacts: recent)
                    }
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                }
                if needle.isEmpty { header }
                if contacts.isEmpty {
                    Text(needle.isEmpty ? "People you chat with or follow appear here." : "No one matches “\(query)”.")
                        .font(.footnote).foregroundStyle(.secondary)
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
                ForEach(letters, id: \.self) { letter in
                    Section {
                        ForEach(sections[letter] ?? []) { contact in
                            contactRow(contact)
                                .listRowInsets(EdgeInsets(top: 6, leading: ModulaLayout.contentInset, bottom: 6,
                                                          trailing: showsIndex ? 34 : ModulaLayout.contentInset))
                        }
                    } header: {
                        sectionTitle(letter)
                    }
                    .id("section-\(letter)")
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .listSectionSpacing(4)
            // Round 59: search is always a field below the title, never in its place.
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search name or @handle")
            .overlay(alignment: .trailing) {
                if showsIndex {
                    // Round 59: kept clear of the floating dock so the bottom letters stay reachable.
                    CallsSectionIndex(letters: letters) { letter in proxy.scrollTo("section-\(letter)", anchor: .top) }
                        .padding(.bottom, CallsHomeView.barClearance)
                }
            }
        }
        .sheet(item: $detail) { contact in 
            Group {
                // Shared-sheet step 5.
                ModulaSheet(sizing: .full) {
                    CallsContactCard(contact: contact)
                }
            }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $importing) {
            Group {
                // Shared-sheet step 5.
                ModulaSheet(sizing: .form) {
                    CallsDeviceContactsSheet()
                }
            }
            .modulaSheetStyle()
        }
        .toolbar {
            if showsHeaderActions, let hub {
                ToolbarItem(placement: .topBarTrailing) {
                    CommunicationHeaderActions(dockState: hub)
                }
            }
        }
    }

    private func sectionTitle(_ text: String) -> some View {
        ModulaSectionHeader(title: text, style: .caption)
    }

    /// Shared full-width swipeable segmented rail (edge fades), plus your contact labels.
    private var filterRail: some View {
        var segments: [ModulaSegmentedControl<String>.Segment] = Filter.allCases.map { .init(id: $0.rawValue, title: $0.title) }
        for label in CallsPersonalStore.shared.usedLabels {
            segments.append(.init(id: "label:" + label, title: label))
        }
        // Light-mode pass: the same quiet text-tab strip Home uses for its feeds.
        return VStack(spacing: 0) {
            ModulaSegmentedControl(segments: segments, selection: $filterID, forceScroll: true,
                                   accessibilityLabel: "Contacts filter", identifier: { "calls.contacts.filter.\($0)" })
                .quietTextTabs()
                .scrollInset(ModulaLayout.contentInset)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(alignment: .bottom) {
            Rectangle()
                .fill(Color.primary.opacity(ModulaQuietTextTabMetrics.hairlineOpacity))
                .frame(height: ModulaQuietTextTabMetrics.hairlineHeight)
                .accessibilityHidden(true)
        }
    }

    @ViewBuilder private var header: some View {
        CallsMyCard()
            .listRowInsets(EdgeInsets(top: 4, leading: ModulaLayout.contentInset, bottom: 4, trailing: ModulaLayout.contentInset))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
        Button { importing = true } label: {
            HStack(spacing: 10) {
                Image(systemName: "person.crop.circle.badge.plus").font(.subheadline).foregroundStyle(.secondary)
                Text("Find friends from iPhone Contacts").font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 40)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modulaGlass(in: Capsule(), interactive: true)
        .listRowInsets(EdgeInsets(top: 2, leading: ModulaLayout.contentInset, bottom: 8, trailing: ModulaLayout.contentInset))
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .accessibilityIdentifier("calls.contacts.import")
    }

    /// Tap: card. Swipe right: voice call. Swipe left: video / message. Hold: menu.
    private func contactRow(_ contact: CallsContact) -> some View {
        Button { detail = contact } label: { CallsPersonRow(contact: contact) }
            .buttonStyle(.plain)
            .listRowBackground(Color.clear)
            .swipeActions(edge: .leading, allowsFullSwipe: true) {
                Button { CallsActions.call(contact, kind: CallsPersonalStore.shared.preferredKind(contact.id), app: app) } label: { Label("Call", systemImage: "phone.fill") }
                    .tint(ModulaSwipeTint.green.color)
            }
            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                Button { CallsActions.message(contact, app: app) } label: { Label("Message", systemImage: "message.fill") }
                    .tint(ModulaSwipeTint.neutral.color)
                Button { CallsActions.call(contact, kind: .video, app: app) } label: { Label("Video", systemImage: "video.fill") }
                    .tint(ModulaSwipeTint.neutralDark.color)
            }
    }
}

/// A–Z scrubber on the trailing edge (drag or tap a letter).
struct CallsSectionIndex: View {
    let letters: [String]
    let jump: (String) -> Void
    @State private var last: String?
    private let rowHeight: CGFloat = 16

    var body: some View {
        VStack(spacing: 0) {
            ForEach(letters, id: \.self) { letter in
                Text(letter).font(.system(size: 11, weight: .semibold, design: .rounded)).foregroundStyle(.secondary)
                    .frame(width: 22, height: rowHeight)
            }
        }
        .padding(.vertical, 6)
        .modulaGlass(in: Capsule(), interactive: false)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { value in
            let index = Int(((value.location.y - 6) / rowHeight).rounded(.down))
            guard letters.indices.contains(index), letters[index] != last else { return }
            last = letters[index]
            HapticEngine.shared.play(.selection)
            jump(letters[index])
        }.onEnded { _ in last = nil })
        .padding(.trailing, 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Section index")
        .accessibilityHidden(true)
    }
}

/// "My card": your avatar, handle and Modula call ID, with a QR to share.
struct CallsMyCard: View {
    @Environment(AppEnvironment.self) private var app
    @State private var showsQR = false
    @State private var showsNumber = false

    private var handle: String { app.auth.account?.primaryHandle ?? "" }
    private var name: String { app.profile.ownProfile?.displayName ?? app.auth.account?.displayName ?? "@\(handle)" }
    private var link: URL? { handle.isEmpty ? nil : ModulaShareLink.profile(handle) }
    private var numberText: String {
        let store = ModulaNumberStore.shared
        guard store.enabled else { return "modula Number off" }
        return "modula Number " + ModulaNumberStore.grouped(store.number)
    }

    var body: some View {
        HStack(spacing: 12) {
            Button { showsNumber = true } label: {
                HStack(spacing: 12) {
                    ModulaAvatar(initials: String(name.prefix(1)).uppercased(), url: app.profile.ownProfile?.avatarURL, size: 44, name: name)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(name).font(.subheadline.weight(.semibold)).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
                        Text(numberText).font(.caption.monospacedDigit()).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("My card, \(name). \(numberText)")
            .accessibilityHint("Opens your modula Number")
            Button { showsQR = true } label: {
                Image(systemName: "qrcode").font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                    .frame(width: 36, height: 36).modulaGlass(in: Circle(), interactive: true)
            }
            .buttonStyle(.plain)
            .disabled(link == nil)
            .accessibilityLabel("Share my card")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .modulaGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: false)
        .sheet(isPresented: $showsQR) {
                // Shared-sheet step 5.
                ModulaSheet(sizing: .form) {
                if let link { CallsMyCardQRSheet(name: name, handle: handle, callID: app.calls.myCallID, link: link) }
                }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $showsNumber) {
            Group {
                // Shared-sheet step 5.
                ModulaSheet(sizing: .full) {
                    ModulaNumberSheet()
                }
            }
            .modulaSheetStyle()
        }
        .task { await app.calls.loadMyCallID() }
        .accessibilityIdentifier("calls.contacts.myCard")
    }
}

struct CallsMyCardQRSheet: View {
    let name: String
    let handle: String
    let callID: String?
    let link: URL
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var shareItem: ShareSheetItem?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 18) {
                    qrCard
                    VStack(spacing: 4) {
                        Text(name).font(.title2.bold()).multilineTextAlignment(.center)
                        Text("@\(handle)").foregroundStyle(.secondary)
                        if let callID { Text("Call ID \(CallsKeypadFormat.format(callID))").font(.subheadline.weight(.semibold)) }
                    }
                    Button {
                        shareItem = ShareSheetItem(.myIdentity(handle: handle, displayName: name, avatarURL: nil))
                    } label: {
                        Label("Share My Card", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.modulaPrimary)
                    HStack(spacing: 10) {
                        glassAction("Copy Handle", "doc.on.doc") {
                            UIPasteboard.general.string = "@\(handle)"
                            app.navigation.flash("Handle copied", symbol: "doc.on.doc")
                        }
                        glassAction("Save Image", "square.and.arrow.down") { saveImage() }
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 12)
                .padding(.bottom, 24)
            }
            .modulaShareSheet(item: $shareItem)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button { dismiss() } label: {
                        Text("Done").font(.body.weight(.semibold)).foregroundStyle(.primary)
                            .padding(.horizontal, 14).frame(minHeight: 34)
                            .modulaGlass(in: Capsule(), interactive: true)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder private var qrCard: some View {
        if let matrix = ModulaQRMatrix.make(link.absoluteString) {
            ModulaBrandedQRCode(matrix: matrix, style: .mono, accent: .black) {
                Image(systemName: "phone.fill").font(.title2.weight(.bold)).foregroundStyle(.black)
            }
            .frame(width: 220, height: 220)
            .padding(20)
            .background(RoundedRectangle(cornerRadius: 28, style: .continuous).fill(.white))
            .accessibilityLabel("QR code for @\(handle)")
        }
    }

    private func glassAction(_ title: String, _ symbol: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Label(title, systemImage: symbol)
                .font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                .frame(maxWidth: .infinity, minHeight: 48)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .modulaGlass(in: Capsule(), interactive: true)
    }

    @MainActor private func saveImage() {
        let card = VStack(spacing: 14) {
            qrCard
            Text(name).font(.title3.bold()).foregroundStyle(.black)
            Text("@\(handle) on modula").font(.subheadline).foregroundStyle(.black.opacity(0.6))
        }
        .padding(28)
        .background(Color.white)
        let renderer = ImageRenderer(content: card)
        renderer.scale = 3
        guard let image = renderer.uiImage else { return }
        Task {
            let ok = (try? await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAsset(from: image)
            }) != nil
            app.navigation.flash(ok ? "Saved to Photos" : "Couldn't save. Check Photos access in Settings.", symbol: ok ? "checkmark.circle" : "exclamationmark.triangle")
        }
    }
}

/// How a contact-card action that pushes a destination leaves its sheet(s) first.
/// Presented directly (Contacts), the card's own dismiss is the only sheet there is.
/// Presented from inside Call Details, dismiss() would close only the card and the
/// destination would push underneath the still-present detail sheet, because
/// NavigationCoordinator.push does not dismiss SwiftUI sheets — so the presenter
/// hands in a dismiss-all that closes the card and the detail sheet, and only then
/// does the destination push.
enum CallsContactNavigation {
    static func perform(dismissAll: (() -> Void)?, dismiss: () -> Void, navigate: () -> Void) {
        if let dismissAll { dismissAll() } else { dismiss() }
        navigate()
    }

    /// CallsActions.call(contact:) pushes a destination in exactly one case: no 1:1
    /// chat yet and the kind is allowed, where it opens the starter chat instead of
    /// dialling. With a chat it dials in place; not allowed, it only flashes a toast.
    static func callOpensStarterChat(conversationID: String?, canStartCall: Bool) -> Bool {
        conversationID == nil && canStartCall
    }
}

/// Contact detail: big avatar, handle, actions, recent calls with them, shared groups, block/remove.
struct CallsContactCard: View {
    let contact: CallsContact
    /// Supplied only when the card is nested inside another sheet (Call Details):
    /// closes this card and the sheet presenting it. Nil when presented directly,
    /// where the card's own dismiss is the whole story.
    var dismissAll: (() -> Void)? = nil
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var confirmBlock = false
    @State private var showsAllCalls = false
    @State private var shareItem: ShareSheetItem?

    private var recents: [CallRecord] {
        app.calls.recents.filter { $0.conversationID == contact.conversationID || $0.other.id == contact.personID }
    }
    private var groups: [Conversation] {
        app.messaging.conversations.filter { $0.kind == .group && $0.participants.contains { $0.id == contact.personID } }
    }

    /// Every action that pushes a destination goes through here, so none of them can
    /// strand that destination under a sheet that is still up. Done, Block and Remove
    /// push nothing and keep the plain dismiss, returning to whatever presented the card.
    private func navigate(_ destination: () -> Void) {
        CallsContactNavigation.perform(dismissAll: dismissAll, dismiss: { dismiss() }, navigate: destination)
    }

    private func call(_ kind: CallMediaKind) {
        if CallsContactNavigation.callOpensStarterChat(conversationID: contact.conversationID,
                                                       canStartCall: app.calls.canStartCall(kind)) {
            navigate { CallsActions.call(contact, kind: kind, app: app) }
        } else {
            CallsActions.call(contact, kind: kind, app: app)
        }
    }

    var body: some View {
        // Speed: filter the history once per render (it was filtered twice).
        let history = recents
        NavigationStack {
            ScrollView {
                VStack(spacing: 20) {
                    identity
                    actions
                    if !history.isEmpty { recentCalls(history) }
                    if !groups.isEmpty { sharedGroups }
                    CallsContactExtrasSection(contact: contact)
                    manage
                }
                .padding(.horizontal, ModulaLayout.contentInset)
                .padding(.vertical, 12)
            }
            .toolbar { ToolbarItem(placement: .confirmationAction) { MessagesDoneButton { dismiss() } } }
            .confirmationDialog("Block \(contact.name)?", isPresented: $confirmBlock, titleVisibility: .visible) {
                Button("Block", role: .destructive) {
                    Task {
                        if await app.messaging.block(contact.participant) {
                            app.navigation.flash("Blocked", symbol: "hand.raised")
                            dismiss()
                        }
                    }
                }
            } message: { Text("They won't be able to message or call you.") }
        }
        .accessibilityIdentifier("calls.contact.card")
    }

    private var identity: some View {
        VStack(spacing: 8) {
            ModulaAvatar(initials: contact.initials, url: contact.avatarURL, size: 104, name: contact.name)
            Text(contact.name).font(.title.bold()).multilineTextAlignment(.center)
            if !contact.handle.isEmpty { Text("@\(contact.handle)").foregroundStyle(.secondary) }
            if contact.mutual { Text("You follow each other").font(.footnote).foregroundStyle(.secondary) }
        }
    }

    private var actions: some View {
        HStack(spacing: 10) {
            action("Message", "message.fill") { navigate { CallsActions.message(contact, app: app) } }
            action("Call", "phone.fill") { call(.audio) }
            action("Video", "video.fill") { call(.video) }
            action("In-Mail", "envelope.fill") { navigate { app.navigation.push(.messages(.inMail(.compose))) } }
        }
    }

    private func recentCalls(_ history: [CallRecord]) -> some View {
        section("Recent calls") {
            Text(CallCopy.historySummary(history))
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            // Recents is only the first account-wide page, minus rows
            // hidden on this iPhone: scope the count and talk time so
            // they never read as the whole history with this person.
            Text("From the recent calls loaded on this iPhone.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
            if let recentsError = app.calls.recentsError {
                HStack(spacing: 10) {
                    Text(recentsError).font(.footnote).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button("Try again") { Task { await app.calls.loadRecents() } }
                        .font(.footnote.weight(.semibold)).frame(minHeight: 44)
                        .accessibilityIdentifier("calls.contact.recents.retry")
                }
            }
            ForEach(showsAllCalls ? Array(history) : Array(history.prefix(6))) { record in
                HStack(spacing: 10) {
                    Image(systemName: record.mediaKind == .video ? "video" : (CallCopy.isMissed(record) ? "phone.down" : "phone"))
                        .frame(width: 22).foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(CallCopy.historyTitle(record)).font(.subheadline).fixedSize(horizontal: false, vertical: true)
                        if let note = CallNotesStore.shared.note(for: record.id) {
                            Label(note, systemImage: "note.text")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 8)
                    Text(record.createdAt.formatted(date: .abbreviated, time: .shortened)).font(.footnote).foregroundStyle(.secondary)
                }
                .frame(minHeight: 36)
                .transition(.opacity)
            }
            if history.count > 6 {
                Button(showsAllCalls ? "Show fewer" : "Show all \(history.count)") {
                    withAnimation(reduceMotion ? nil : .snappy) { showsAllCalls.toggle() }
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
            }
        }
    }

    private var sharedGroups: some View {
        section("Groups in common") {
            ForEach(groups) { chat in
                Button { navigate { app.navigation.push(.messages(.conversation(chat.id))) } } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "person.3.fill").frame(width: 22).foregroundStyle(.secondary)
                        Text(app.messaging.title(for: chat)).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var manage: some View {
        section(nil) {
            if let id = contact.conversationID {
                row(app.calls.isFavourite(id) ? "Remove from Favourites" : "Add to Favourites", app.calls.isFavourite(id) ? "star.slash" : "star") {
                    app.calls.toggleFavourite(id)
                }
            }
            row("View Identity", "person.crop.circle") { navigate { CallsActions.profile(contact, app: app) } }
            if !contact.handle.isEmpty { row("Copy Handle", "doc.on.doc") { CallsActions.copyHandle(contact, app: app) } }
            if let payload = contact.sharePayload {
                Button { shareItem = ShareSheetItem(payload) } label: {
                    rowLabel("Share Contact", "square.and.arrow.up")
                }
                .buttonStyle(.plain)
            }
            row("Remove from Contacts", "person.crop.circle.badge.minus") {
                CallsLocalStore.shared.hide(contact.id)
                dismiss()
            }
            if app.messaging.capabilities.block {
                row("Block \(contact.name)", "hand.raised") { confirmBlock = true }
            }
        }
        .modulaShareSheet(item: $shareItem)
    }

    private func action(_ title: String, _ symbol: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            VStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 18, weight: .semibold))
                Text(title).font(.caption.weight(.semibold)).fixedSize()
            }
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity, minHeight: 62)
            .modulaGlass(in: RoundedRectangle(cornerRadius: 18, style: .continuous), interactive: true)
        }
        .buttonStyle(ModulaPressStyle(scale: 0.95, haptic: nil))
        .accessibilityLabel(title)
    }

    private func section<Content: View>(_ title: String?, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title { Text(title).font(.footnote.weight(.semibold)).foregroundStyle(.secondary).padding(.leading, 4) }
            VStack(alignment: .leading, spacing: 2) { content() }
                .padding(.horizontal, 14).padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .modulaGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: false)
        }
    }

    private func row(_ title: String, _ symbol: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { rowLabel(title, symbol) }.buttonStyle(.plain)
    }

    private func rowLabel(_ title: String, _ symbol: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).frame(width: 22).foregroundStyle(.primary)
            Text(title).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }
}

/// iPhone Contacts → Modula, matched ON DEVICE only (names compared with people you already know
/// here). Nothing is uploaded; there's no server contact-matching capability.
struct CallsDeviceContactsSheet: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    enum Phase { case intro, loading, denied, done }
    @State private var phase: Phase = .intro
    @State private var onModula: [CallsContact] = []
    @State private var others: [String] = []
    @State private var shareItem: ShareSheetItem?
    private static let invite = ModulaShareLink.base

    var body: some View {
        NavigationStack {
            List {
                switch phase {
                case .intro:
                    Section {
                        Text("modula checks your iPhone Contacts on this device to spot people you already know here. Nothing is uploaded.")
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Continue") { Task { await load() } }
                            .font(.body.weight(.semibold)).foregroundStyle(.primary)
                    }
                case .loading:
                    ProgressView("Checking on this iPhone…")
                case .denied:
                    Text("Contacts access is off. Turn it on in Settings › Privacy & Security › Contacts.")
                        .fixedSize(horizontal: false, vertical: true)
                case .done:
                    Section("On modula") {
                        if onModula.isEmpty { Text("No matches yet.").foregroundStyle(.secondary) }
                        ForEach(onModula) { contact in CallsPersonRow(contact: contact) }
                    }
                    Section("Invite") {
                        ForEach(others.prefix(300), id: \.self) { name in
                            HStack {
                                Text(name).fixedSize(horizontal: false, vertical: true)
                                Spacer(minLength: 8)
                                Button {
                                    shareItem = ShareSheetItem(.link(url: Self.invite, title: "Join me on modula"))
                                } label: {
                                    Text("Invite").font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .navigationTitle("Find Friends")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { MessagesDoneButton { dismiss() } } }
            .modulaShareSheet(item: $shareItem)
        }
    }

    private func load() async {
        phase = .loading
        let granted = (try? await CNContactStore().requestAccess(for: .contacts)) ?? false
        guard granted else { phase = .denied; return }
        let names = await Task.detached(priority: .userInitiated) { () -> [String] in
            var out: [String] = []
            let keys = [CNContactGivenNameKey, CNContactFamilyNameKey] as [CNKeyDescriptor]
            let request = CNContactFetchRequest(keysToFetch: keys)
            try? CNContactStore().enumerateContacts(with: request) { contact, _ in
                let name = [contact.givenName, contact.familyName].filter { !$0.isEmpty }.joined(separator: " ")
                if !name.isEmpty { out.append(name) }
            }
            return out
        }.value
        let known = CallsDirectory.all(app)
        var matched: [CallsContact] = []
        var rest: [String] = []
        for name in Set(names).sorted() {
            if let hit = known.first(where: { $0.name.compare(name, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }) {
                if !matched.contains(hit) { matched.append(hit) }
            } else {
                rest.append(name)
            }
        }
        onModula = matched
        others = rest
        phase = .done
    }
}

// MARK: Keypad

enum CallsKeypadFormat {
    /// "8794" → "879 4", "1234567890" → "123 456 7890" (groups of three, a trailing four).
    static func format(_ digits: String) -> String {
        guard digits.count > 3, !digits.hasPrefix("@") else { return digits }
        var groups: [String] = []
        var rest = Substring(digits)
        while rest.count > 4 || (rest.count == 4 && groups.isEmpty) {
            groups.append(String(rest.prefix(3)))
            rest = rest.dropFirst(3)
        }
        if !rest.isEmpty { groups.append(String(rest)) }
        return groups.joined(separator: " ")
    }

    private static let t9: [Character: Character] = {
        var map: [Character: Character] = [:]
        let pairs: [(Character, String)] = [("2", "abc"), ("3", "def"), ("4", "ghi"), ("5", "jkl"), ("6", "mno"), ("7", "pqrs"), ("8", "tuv"), ("9", "wxyz")]
        for (digit, letters) in pairs {
            for letter in letters { map[letter] = digit }
        }
        return map
    }()

    static func t9Digits(_ text: String) -> String {
        String(text.lowercased().folding(options: .diacriticInsensitive, locale: nil).compactMap { t9[$0] })
    }

    /// People whose name (any word) or handle spells the typed digits on the keypad letters.
    static func t9Matches(_ digits: String, in contacts: [CallsContact]) -> [CallsContact] {
        guard digits.count >= 2, digits.allSatisfy(\.isNumber) else { return [] }
        return contacts.filter { c in
            var words = c.name.split(separator: " ").map { t9Digits(String($0)) }
            words.append(t9Digits(c.handle))
            return words.contains { $0.hasPrefix(digits) }
        }
    }
}

/// One round glass key (Phone sizes): digit with letters underneath, haptic + optional DTMF tone.
struct CallsKeypadKey: View {
    let digit: String
    let letters: String
    var tones = true
    let onTap: () -> Void
    var onLongPress: () -> Void = {}
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// C2 V8: brief teal flash on tap; cleared shortly after so it fades out.
    @State private var flash = false

    var body: some View {
        Button {
            HapticEngine.shared.play(.selection)
            if tones { Self.playTone(digit) }
            if !reduceMotion {
                flash = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                    withAnimation(.easeOut(duration: 0.18)) { flash = false }
                }
            }
            onTap()
        } label: {
            VStack(spacing: -2) {
                glyph
                Text(letters.isEmpty ? " " : letters)
                    .font(.system(size: 10, weight: .bold))
                    .tracking(1.8)
                    .opacity(letters.isEmpty ? 0 : 1)
            }
            .foregroundStyle(.primary)
            .frame(width: 80, height: 80)
            .modulaGlass(in: Circle(), interactive: true)
            // C2 V8: brief teal flash on tap (0.16 opacity, fades in 0.18 s).
            .overlay(Circle().fill(Color.modulaPrimaryFill).opacity(flash ? 0.16 : 0))
            .contentShape(Circle())
        }
        .buttonStyle(CallPressStyle())
        .simultaneousGesture(LongPressGesture(minimumDuration: 0.5).onEnded { _ in onLongPress() })
        .accessibilityLabel(letters.isEmpty ? digit : "\(digit), \(letters)")
        .accessibilityHint(digit == "0" ? "Hold for plus" : (digit == "*" ? "Hold to type a handle" : ""))
        .accessibilityIdentifier("calls.key.\(digit)")
    }

    /// Optically matched glyphs: Phone draws * and # larger than a plain text asterisk.
    @ViewBuilder private var glyph: some View {
        switch digit {
        case "*":
            Image(systemName: "asterisk").font(.system(size: 28, weight: .regular)).frame(height: 45)
        case "#":
            Image(systemName: "number").font(.system(size: 29, weight: .regular)).frame(height: 45)
        default:
            Text(digit).font(.system(size: 38, weight: .regular)).frame(height: 45)
        }
    }

    /// System DTMF sounds (1200–1211); system sounds stay quiet when the ringer is on silent.
    static func playTone(_ digit: String) {
        let id: Int
        switch digit {
        case "*": id = 1210
        case "#": id = 1211
        default:
            guard let n = Int(digit) else { return }
            id = 1200 + n
        }
        AudioServicesPlaySystemSound(SystemSoundID(id))
    }
}

/// Full-width bright-green call button. Tap: voice. Touch and hold: voice or video.
struct CallsGreenCallButton: View {
    var working = false
    /// C2 V9: teal glow when an entry is present and the button can place a call.
    var ready = false
    let place: (CallMediaKind) -> Void
    static let green = Color(red: 0.2, green: 0.78, blue: 0.35)
    var body: some View {
        Button { place(.audio) } label: {
            Group {
                if working { ProgressView().tint(.white) } else { Image(systemName: "phone.fill").font(.system(size: 32, weight: .semibold)) }
            }
            .foregroundStyle(.white)
            .frame(width: 80, height: 80)
            .background(Circle().fill(Self.green))
            // No glow: `modulaPrimaryFill` is `.label`, so the old "teal" ready glow
            // was a black halo in Light Mode bleeding down onto the floating dock.
        }
        .buttonStyle(CallPressStyle())
        .contextMenu {
            Button("Voice Call", systemImage: "phone") { place(.audio) }
            Button("Video Call", systemImage: "video") { place(.video) }
        }
        .accessibilityLabel("Call")
        .accessibilityHint("Touch and hold for voice or video")
        .accessibilityIdentifier("calls.keypad.call")
    }
}

/// Apple Phone-style full-screen keypad. The field takes a numeric Modula call ID or, via the "@"
/// key (or holding *), an @handle typed with the system keyboard with live search and avatars.
struct CallsKeypad: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppEnvironment.self) private var app
    /// The Communications hub this keypad lives in (nil outside the hub).
    @Environment(CommunicationDockState.self) private var hub: CommunicationDockState?
    /// Hub page only: draw the shared header action group (people, +,
    /// overflow) with the keypad's own options folded into the one
    /// overflow menu, instead of the keypad's separate group below.
    var showsHeaderActions: Bool = false
    @AppStorage("calls.keypad.tones") private var tones = true
    @Environment(\.accessibilityReduceMotion) private var keypadReduceMotion
    @State private var entry = ""
    @State private var handleMode = false
    @State private var working = false
    @State private var note: String?
    @State private var showsAllMatches = false
    @State private var remote: [DiscoverPerson] = []
    @State private var speedDialDigit: CallsPreferencesSheet.SpeedDigit?
    @State private var showsPreferences = false
    @FocusState private var fieldFocused: Bool

    private static let keys: [(String, String)] = [
        ("1", ""), ("2", "ABC"), ("3", "DEF"),
        ("4", "GHI"), ("5", "JKL"), ("6", "MNO"),
        ("7", "PQRS"), ("8", "TUV"), ("9", "WXYZ"),
        ("*", ""), ("0", "+"), ("#", ""),
    ]

    private var handleQuery: String { entry.trimmingCharacters(in: CharacterSet(charactersIn: "@ ")).lowercased() }
    private var caps: CallsCapabilities { app.calls.capabilities }
    private var local: CallsLocalStore { .shared }
    private var t9: [CallsContact] { CallsKeypadFormat.t9Matches(entry, in: CallsDirectory.all(app)) }
    private var handleContacts: [CallsContact] {
        let q = handleQuery
        return CallsDirectory.all(app).filter { q.isEmpty || $0.handle.lowercased().hasPrefix(q) || $0.name.lowercased().contains(q) }
    }
    private var matchedContact: CallsContact? {
        if handleMode { return handleContacts.first { $0.handle.lowercased() == handleQuery } }
        let matches = t9
        return matches.count == 1 ? matches.first : nil
    }

    var body: some View {
        VStack(spacing: 0) {
            if handleMode {
                handlePanel
            } else {
                Spacer(minLength: 4)
                display
                suggestionRow
                Spacer(minLength: 10)
                grid
            }
        }
        .padding(.horizontal, ModulaLayout.contentInset)
        .padding(.bottom, handleMode ? 0 : CallsHomeView.barClearance + 16)
        // ⋯ and Add-to-Favourites sit in the navigation bar, level with Back.
        // In the hub the shared header group takes this slot and the
        // keypad's items ride in its overflow menu (keypadExtras), so the
        // keypad no longer adds a second overflow beside the shared one.
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if showsHeaderActions, let hub {
                    CommunicationHeaderActions(dockState: hub) { keypadExtras }
                } else {
                    topBarItems
                }
            }
        }
        .sheet(item: $speedDialDigit) { item in 
            Group {
                // Shared-sheet step 5.
                ModulaSheet(sizing: .form) {
                    CallsSpeedDialPicker(digit: item.id)
                }
            }
            .modulaSheetStyle()
        }
        .sheet(isPresented: $showsPreferences) {
            Group {
                // Shared-sheet step 5.
                ModulaSheet(sizing: .form) {
                    CallsPreferencesSheet()
                }
            }
            .modulaSheetStyle()
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.2), value: handleMode)
        .animation(reduceMotion ? nil : .snappy(duration: 0.15), value: entry.isEmpty)
        .accessibilityIdentifier("calls.keypad")
    }

    // Add to favourites (once a known person is typed) · options.
    // One shared capsule: the star (only once a known person is typed) and
    // the options menu, with a separator between them when both are present.
    @ViewBuilder private var topBarItems: some View {
        ModulaHeaderActionGroup {
            if let id = matchedContact?.conversationID {
                let on = app.calls.isFavourite(id)
                Button {
                    app.calls.toggleFavourite(id)
                    app.navigation.flash(on ? "Removed from Favourites" : "Added to Favourites", symbol: "star")
                } label: {
                    Image(systemName: on ? "star.fill" : "star")
                }
                .accessibilityLabel(on ? "Remove from Favourites" : "Add to Favourites")
            }
            Menu {
                Toggle(isOn: $tones) { Label("Key Tones", systemImage: "speaker.wave.2") }
                Button("Speed Dial & Call Settings", systemImage: "slider.horizontal.3") { showsPreferences = true }
                if !local.recentDials.isEmpty {
                    Button("Clear Recent Dials", systemImage: "clock.arrow.circlepath") { local.clearDials() }
                }
            } label: {
                Image(systemName: "ellipsis")
            }
            .accessibilityLabel("Keypad options")
        }
    }

    /// The keypad's own options as a section of the shared header group's
    /// single overflow menu: the same items `topBarItems` offers standalone
    /// (the star becomes a menu item here, so the pill keeps one shape).
    @ViewBuilder private var keypadExtras: some View {
        Section {
            if let id = matchedContact?.conversationID {
                let on = app.calls.isFavourite(id)
                Button {
                    app.calls.toggleFavourite(id)
                    app.navigation.flash(on ? "Removed from Favourites" : "Added to Favourites", symbol: "star")
                } label: {
                    Label(on ? "Remove from Favourites" : "Add to Favourites", systemImage: on ? "star.fill" : "star")
                }
            }
            Toggle(isOn: $tones) { Label("Key Tones", systemImage: "speaker.wave.2") }
            Button("Speed Dial & Call Settings", systemImage: "slider.horizontal.3") { showsPreferences = true }
            if !local.recentDials.isEmpty {
                Button("Clear Recent Dials", systemImage: "clock.arrow.circlepath") { local.clearDials() }
            }
        }
    }

    private var display: some View {
        VStack(spacing: 6) {
            Text(entry.isEmpty ? " " : CallsKeypadFormat.format(entry))
                .font(.system(size: 40, weight: .regular).monospacedDigit())
                .foregroundStyle(.primary)
                // Digits roll in/out as they're typed or deleted (instant under Reduce Motion).
                .contentTransition(keypadReduceMotion ? .identity : .numericText(countsDown: false))
                .animation(keypadReduceMotion ? nil : .snappy(duration: 0.18), value: entry)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.6)
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 52)
                .contentShape(Rectangle())
                .contextMenu {
                    Button("Paste", systemImage: "doc.on.clipboard") { paste() }
                    if !entry.isEmpty {
                        Button("Copy", systemImage: "doc.on.doc") { UIPasteboard.general.string = entry }
                    }
                }
                .accessibilityLabel(entry.isEmpty ? "No number entered" : entry)
                .accessibilityHint("Touch and hold to paste")
                .accessibilityIdentifier("calls.keypad.display")
            Text(note ?? hint)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var hint: String {
        if entry.isEmpty { return "Call ID, or tap @ for a handle" }
        return caps.callIDs ? "modula call ID" : "Call IDs are coming soon"
    }

    /// Phone's suggestion row: best match (+ "N more"), or recent dials while empty.
    @ViewBuilder private var suggestionRow: some View {
        let matches = t9
        if entry.isEmpty, !local.recentDials.isEmpty {
            recentDialsRow
        } else if let first = matches.first {
            HStack(spacing: 10) {
                Button { CallsActions.call(first, kind: .audio, app: app) } label: {
                    HStack(spacing: 8) {
                        ModulaAvatar(initials: first.initials, url: first.avatarURL, size: 26, name: first.name)
                        Text(first.name).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .buttonStyle(.plain)
                .contextMenu { CallsContactMenu(contact: first) }
                if matches.count > 1 {
                    Button("\(matches.count - 1) more") { showsAllMatches = true }
                        .font(.subheadline).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 12).frame(minHeight: 36)
            .modulaGlass(in: Capsule(), interactive: false)
            .padding(.top, 6)
            .sheet(isPresented: $showsAllMatches) {
                Group {
                    // Shared-sheet step 5.
                    ModulaSheet(sizing: .form) {
                        allMatches(matches)
                    }
                }
                .modulaSheetStyle()
            }
        } else {
            Color.clear.frame(height: 44)
        }
    }

    private var recentDialsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(local.recentDials, id: \.self) { dial in
                    Button {
                        entry = dial
                        handleMode = dial.hasPrefix("@")
                    } label: {
                        Label(CallsKeypadFormat.format(dial), systemImage: "clock")
                            .font(.footnote.weight(.semibold)).foregroundStyle(.primary)
                            .padding(.horizontal, 12).frame(minHeight: 32)
                            .modulaGlass(in: Capsule(), interactive: true)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Recent: \(dial)")
                }
            }
            .padding(.vertical, 6)
        }
        .modulaHorizontalRail()
        .frame(minHeight: 44)
    }

    private func allMatches(_ matches: [CallsContact]) -> some View {
        NavigationStack {
            List(matches) { contact in
                Button {
                    showsAllMatches = false
                    CallsActions.call(contact, kind: .audio, app: app)
                } label: { CallsPersonRow(contact: contact) }
                .buttonStyle(.plain)
                .listRowBackground(Color.clear)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .navigationTitle("Matches")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { MessagesDoneButton { showsAllMatches = false } } }
        }
    }

    private var grid: some View {
        Grid(horizontalSpacing: 26, verticalSpacing: 16) {
            ForEach(0..<4, id: \.self) { row in
                GridRow {
                    ForEach(0..<3, id: \.self) { column in
                        let key = Self.keys[row * 3 + column]
                        CallsKeypadKey(digit: key.0, letters: key.1, tones: tones) {
                            append(key.0)
                        } onLongPress: {
                            longPress(key.0)
                        }
                        .modulaAppear(delay: reduceMotion ? 0 : Double(row * 3 + column) * 0.02)
                    }
                }
            }
            // @ · call · delete share the digit columns, so all three line up under * 0 #.
            GridRow {
                handleKey
                    .modulaAppear(delay: reduceMotion ? 0 : 0.24)
                CallsGreenCallButton(working: working, ready: !entry.isEmpty) { place($0) }
                    .modulaAppear(delay: reduceMotion ? 0 : 0.26)
                deleteKey
                    .modulaAppear(delay: reduceMotion ? 0 : 0.28)
            }
        }
    }

    private var handleKey: some View {
            Button { switchToHandle() } label: {
                Text("@").font(.system(size: 30, weight: .regular)).foregroundStyle(.primary)
                    .frame(width: 80, height: 80)
                    .modulaGlass(in: Circle(), interactive: true)
            }
            .buttonStyle(CallPressStyle())
            .accessibilityLabel("Type a handle")
            .accessibilityIdentifier("calls.keypad.handle")
    }

    private var deleteKey: some View {
            Button {
                if !entry.isEmpty { entry.removeLast() }
                note = nil
                HapticEngine.shared.play(.selection)
            } label: {
                // Same light glass circle as `@` opposite it, with the outline glyph:
                // the filled `delete.left.fill` on its own read as a heavy black blob.
                Image(systemName: "delete.left").font(.system(size: 28, weight: .regular)).foregroundStyle(.primary)
                    .frame(width: 80, height: 80)
                    .modulaGlass(in: Circle(), interactive: true)
                    .contentShape(Circle())
            }
            .buttonStyle(CallPressStyle())
            .simultaneousGesture(LongPressGesture(minimumDuration: 0.5).onEnded { _ in
                entry = ""
                HapticEngine.shared.play(.selection)
            })
            .opacity(entry.isEmpty ? 0 : 1)
            .disabled(entry.isEmpty)
            .accessibilityLabel("Delete")
            .accessibilityHint("Hold to clear")
            .accessibilityHidden(entry.isEmpty)
    }

    // Handle mode: system keyboard, live search (your chats/follows first, then Modula people search).
    private var handlePanel: some View {
        let locals = Array(handleContacts.prefix(8))
        let localHandles = Set(locals.map { $0.handle.lowercased() })
        let others = Array(remote.filter { !localHandles.contains($0.handle.lowercased()) }.prefix(8))
        return VStack(spacing: 12) {
            HStack(spacing: 10) {
                HStack(spacing: 4) {
                    Text("@").font(.title2).foregroundStyle(.secondary)
                    TextField("handle", text: Binding(
                        get: { handleQuery },
                        set: { entry = "@" + $0.replacingOccurrences(of: "@", with: "").replacingOccurrences(of: " ", with: "") }
                    ))
                    .font(.title2)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.twitter)
                    .focused($fieldFocused)
                    .submitLabel(.go)
                    .onSubmit { place(.audio) }
                    .accessibilityIdentifier("calls.keypad.field")
                }
                .padding(.horizontal, 16).frame(minHeight: 52)
                .modulaGlass(in: Capsule(), interactive: true)
                Button {
                    handleMode = false
                    entry = ""
                    fieldFocused = false
                } label: {
                    Image(systemName: "circle.grid.3x3.fill").font(.body.weight(.semibold)).foregroundStyle(.primary)
                        .frame(width: 52, height: 52).modulaGlass(in: Circle(), interactive: true)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back to keypad")
            }
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(locals) { contact in suggestion(contact) }
                    ForEach(others) { person in
                        suggestion(CallsContact(id: person.handle.lowercased(), personID: person.id, handle: person.handle,
                                                name: person.displayName.isEmpty ? "@\(person.handle)" : person.displayName,
                                                avatarURL: person.avatarURL))
                    }
                    if locals.isEmpty && others.isEmpty && !handleQuery.isEmpty {
                        Text("No one found for @\(handleQuery).").font(.footnote).foregroundStyle(.secondary).padding(.top, 12)
                    }
                }
            }
            .contentMargins(.bottom, CallsHomeView.barClearance + 104, for: .scrollContent)
            .scrollDismissesKeyboard(.interactively)
            .frame(maxHeight: .infinity)
            .overlay(alignment: .bottom) {
                // Floats on its own shadow, no backdrop band; the list scrolls underneath.
                CallsGreenCallButton(working: working, ready: !entry.isEmpty) { place($0) }
                    .padding(.bottom, CallsHomeView.barClearance + 12)
                    .frame(maxWidth: .infinity)
            }
        }
        .padding(.top, 8)
        .onAppear { fieldFocused = true }
        .task(id: handleQuery) {
            let q = handleQuery
            guard q.count >= 2 else { remote = []; return }
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            let page = try? await GreenfieldDiscoverRepository(client: app.client).search(query: q, entityType: "profile", cursor: nil)
            guard !Task.isCancelled else { return }
            let own = app.auth.account?.primaryHandle.lowercased()
            remote = (page?.results.compactMap(\.person) ?? []).filter { $0.handle.lowercased() != own }
        }
    }

    private func suggestion(_ contact: CallsContact) -> some View {
        VStack(spacing: 0) {
            Button { select(contact) } label: { CallsPersonRow(contact: contact) }
                .buttonStyle(.plain)
                .padding(.vertical, 8)
            Divider().padding(.leading, 52)
        }
    }

    private func select(_ contact: CallsContact) {
        entry = "@" + contact.handle
        fieldFocused = false
        HapticEngine.shared.play(.selection)
    }

    private func switchToHandle() {
        if !entry.hasPrefix("@") { entry = "@" }
        handleMode = true
        HapticEngine.shared.play(.selection)
    }

    private func longPress(_ key: String) {
        if key == "0" {
            entry.append("+")
            HapticEngine.shared.play(.selection)
        } else if key == "*" {
            switchToHandle()
        } else if let n = Int(key), (1...9).contains(n), entry.isEmpty {
            // Speed dial: hold 1–9 on an empty keypad.
            if let slot = CallsPersonalStore.shared.speedDial(key),
               let contact = CallsDirectory.all(app).first(where: { $0.id == slot.id }) {
                CallsActions.call(contact, kind: CallsPersonalStore.shared.preferredKind(contact.id), app: app)
            } else {
                speedDialDigit = CallsPreferencesSheet.SpeedDigit(id: key)
            }
        }
    }

    private func append(_ key: String) {
        guard entry.count < 24 else { return }
        entry.append(key)
        note = nil
    }

    private func paste() {
        guard let raw = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return }
        if raw.hasPrefix("@") || raw.contains(where: \.isLetter) {
            entry = "@" + raw.filter { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "." }
            handleMode = true
        } else {
            entry = String(raw.filter { $0.isNumber || $0 == "+" || $0 == "*" || $0 == "#" }.prefix(24))
        }
    }

    private func place(_ kind: CallMediaKind) {
        // Empty keypad + call = bring back the last dial (Phone behaviour).
        if entry.isEmpty || entry == "@", let last = local.recentDials.first {
            entry = last
            handleMode = last.hasPrefix("@")
            return
        }
        guard !entry.isEmpty, entry != "@", !working else { return }
        guard caps.canCall else { return CallsActions.comingSoon(app) }
        local.noteDial(entry)
        if handleMode || entry.hasPrefix("@") {
            let q = handleQuery
            if let chat = app.messaging.directConversation(with: q) {
                CallsActions.call(chat.id, kind: kind, app: app)
            } else {
                app.navigation.flash("Say hi first, then you can call", symbol: "message")
                app.navigation.push(.messages(.direct(q)))
            }
            return
        }
        // A single keypad-letters match (e.g. 2-6-2 → "Ana") calls them directly.
        if !caps.callIDs, t9.count == 1, let contact = t9.first {
            return CallsActions.call(contact, kind: kind, app: app)
        }
        guard caps.callIDs else {
            app.navigation.flash("Call IDs are coming soon", symbol: "number")
            return
        }
        guard CallIDFormat.isValid(entry, caps: caps) else {
            note = "Call IDs are \(caps.callIDMinLength)–\(caps.callIDMaxLength) digits."
            return
        }
        working = true
        let id = entry
        Task {
            defer { working = false }
            let found: CallIDLookup
            switch await app.calls.lookupCallID(id) {
            case .found(let lookup):
                found = lookup
            case .notFound:
                note = "No one has the call ID \(CallsKeypadFormat.format(id))."
                return
            case .failed:
                note = "That call ID could not be checked. Check your connection and try again."
                return
            case .cancelled:
                return
            }
            if let conversationID = found.conversationID {
                CallsActions.call(conversationID, kind: kind, app: app)
            } else if !found.party.handle.isEmpty {
                app.navigation.flash("Say hi first, then you can call", symbol: "message")
                app.navigation.push(.messages(.direct(found.party.handle)))
            }
        }
    }
}

// MARK: - Settings › Calls: claim a Modula call ID

struct CallIDSettingsRow: View {
    @Environment(AppEnvironment.self) private var app
    @State private var showsSheet = false

    private var subtitle: String {
        guard app.calls.capabilities.callIDs else { return "Coming soon" }
        if let myCallID = app.calls.myCallID { return myCallID }
        if app.calls.myCallIDError != nil { return "Could not load" }
        return app.calls.myCallIDLoaded ? "Not claimed" : "Loading…"
    }

    var body: some View {
        Button { showsSheet = true } label: {
            HStack(spacing: 12) {
                Image(systemName: "number").font(.body.weight(.semibold)).frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text("modula call ID").font(.headline)
                    Text(subtitle)
                        .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(16)
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.plain)
        .modulaGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .sheet(isPresented: $showsSheet) {
            Group {
                // Shared-sheet step 5.
                ModulaSheet(sizing: .form) {
                    CallIDClaimSheet()
                }
            }
            .modulaSheetStyle()
        }
        .task(id: app.calls.capabilities.callIDs) { await app.calls.loadMyCallID() }
        .accessibilityIdentifier("settings.calls.callID")
    }
}

struct CallIDClaimSheet: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ""
    @State private var error: String?
    @State private var saving = false

    var body: some View {
        let caps = app.calls.capabilities
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                Text("A short number people can type on the modula keypad to call you. It's an app ID, not a phone number, and it never reaches the phone network.")
                    .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                if let current = app.calls.myCallID {
                    HStack {
                        Text("Your ID").foregroundStyle(.secondary)
                        Spacer()
                        Text(current).font(.title3.monospacedDigit().weight(.semibold)).textSelection(.enabled)
                    }
                    .padding(16)
                    .modulaGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: false)
                }
                TextField(caps.callIDs ? "\(caps.callIDMinLength)–\(caps.callIDMaxLength) digits" : "Coming soon", text: $draft)
                    .keyboardType(.numberPad)
                    .font(.title2.monospacedDigit())
                    .padding(.horizontal, 16)
                    .frame(minHeight: 56)
                    .modulaGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: true)
                    .disabled(!caps.callIDs)
                    .onChange(of: draft) { _, value in
                        let digits = String(value.filter(\.isNumber).prefix(caps.callIDMaxLength))
                        if digits != value { draft = digits }
                        error = nil
                    }
                    .accessibilityIdentifier("calls.callID.field")
                if caps.callIDs, let loadError = app.calls.myCallIDError {
                    Text(loadError).font(.footnote).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("calls.callID.load-error")
                    Button("Try again") { Task { await app.calls.loadMyCallID() } }
                        .font(.footnote.weight(.semibold)).frame(minHeight: 44)
                        .accessibilityIdentifier("calls.callID.retry")
                } else if caps.callIDs, !app.calls.myCallIDLoaded {
                    HStack { ProgressView(); Text("Loading your call ID…").foregroundStyle(.secondary) }
                        .font(.footnote)
                }
                if let error { Text(error).font(.footnote).foregroundStyle(.secondary) }
                if !caps.callIDs {
                    Label("Claiming call IDs is coming soon.", systemImage: "clock").font(.footnote).foregroundStyle(.secondary)
                }
                Button {
                    saving = true
                    Task {
                        error = await app.calls.claimCallID(draft)
                        saving = false
                        if error == nil { HapticEngine.shared.play(.success); draft = "" }
                    }
                } label: {
                    Text(saving ? "Claiming…" : (app.calls.myCallID == nil ? "Claim ID" : "Change ID")).frame(maxWidth: .infinity)
                }
                .buttonStyle(.modulaPrimaryWide)
                // Claiming stays off until the current ID is known, so
                // a failed load can never quietly replace a claimed ID.
                .disabled(!caps.callIDs || saving || !app.calls.myCallIDLoaded || app.calls.myCallIDError != nil || !CallIDFormat.isValid(draft, caps: caps))
                .accessibilityIdentifier("calls.callID.claim")
                Spacer()
            }
            .padding(ModulaLayout.contentInset)
            .navigationTitle("modula Call ID")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { MessagesDoneButton { dismiss() } } }
        }
        .task(id: app.calls.capabilities.callIDs) { await app.calls.loadMyCallID() }
    }
}


// MARK: - Modula Connect (preview) entry points

enum ConnectPreview {
    /// Bundled React Native module (runtime/src/modules/connect), mock data only.
    static let moduleID = "digital.modula.connect"
}

/// Settings › Connect › Phone Numbers: opens the Connect preview module.
struct ConnectPhoneNumbersRow: View {
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        Button { app.navigation.open(.module(ConnectPreview.moduleID, localPath: nil)) } label: {
            HStack(spacing: 12) {
                ModulaConnectMark(size: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Phone Numbers").font(.headline)
                    Text("modula Connect · Preview").font(.footnote).foregroundStyle(.secondary)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(16)
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.plain)
        .modulaGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .accessibilityIdentifier("settings.connect.phoneNumbers")
    }
}

/// Modules Dock: a built-in row for the Connect preview (it isn't a catalogue
/// product). A row like every other in the panel, not a glass card.
struct ConnectDockTile: View {
    var open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: ModulaSpacing.sm) {
                ModulaConnectMark(size: 32)
                VStack(alignment: .leading, spacing: 1) {
                    Text("modula Connect").font(.body).foregroundStyle(.primary)
                    Text("Get your modula Number · Preview").font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("accessory.module.connect")
    }
}

// MARK: - Modula Connect brand (t237u)

/// The Modula Connect mark: a black/white squircle with a signal dot and two arcs.
/// Arcs pulse outward once on appear (static under Reduce Motion).
struct ModulaConnectMark: View {
    var size: CGFloat = 44
    var animated = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var lit = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
        ZStack {
            shape.fill(Color.modulaPrimaryFill)
            ModulaConnectGlyph(progress: lit || reduceMotion || !animated ? 1 : 0.0)
                .stroke(Color.modulaOnPrimary, style: StrokeStyle(lineWidth: max(1.6, size * 0.075), lineCap: .round))
                .frame(width: size * 0.58, height: size * 0.58)
            Circle().fill(Color.modulaOnPrimary)
                .frame(width: size * 0.16, height: size * 0.16)
                .offset(x: -size * 0.12, y: size * 0.12)
        }
        .frame(width: size, height: size)
        .overlay(shape.strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5))
        .onAppear {
            guard animated, !reduceMotion else { return }
            withAnimation(reduceMotion ? nil : .spring(response: 0.7, dampingFraction: 0.8).delay(0.1)) { lit = true }
        }
        .accessibilityHidden(true)
    }
}

/// Two quarter arcs from the bottom-left corner; `progress` draws them in.
struct ModulaConnectGlyph: Shape {
    var progress: Double
    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let origin = CGPoint(x: rect.minX + rect.width * 0.29, y: rect.maxY - rect.height * 0.29)
        for (i, r) in [0.42, 0.72].enumerated() {
            let radius = rect.width * r
            let sweep = 90.0 * max(0, min(1, progress * 1.4 - Double(i) * 0.4))
            guard sweep > 0 else { continue }
            p.move(to: CGPoint(x: origin.x, y: origin.y - radius))
            p.addRelativeArc(center: origin, radius: radius, startAngle: .degrees(-90), delta: .degrees(sweep))
        }
        return p
    }
}

/// Mark + "Modula Connect" wordmark, optionally with the hero line.
struct ModulaConnectLogo: View {
    var markSize: CGFloat = 32
    var showsTagline = false
    var animated = true

    var body: some View {
        HStack(spacing: markSize * 0.32) {
            ModulaConnectMark(size: markSize, animated: animated)
            VStack(alignment: .leading, spacing: 1) {
                (Text("modula ").font(.system(size: markSize * 0.5, weight: .regular))
                 + Text("Connect").font(.system(size: markSize * 0.5, weight: .heavy)))
                    .foregroundStyle(.primary)
                    .fixedSize()
                if showsTagline {
                    Text("Your number. Your way.")
                        .font(.system(size: max(11, markSize * 0.32), weight: .medium))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(showsTagline ? "modula Connect. Your number. Your way." : "modula Connect")
    }
}

/// Branded opening splash for the Connect module (instead of the generic "Opening…" card).
struct ConnectOpeningSplash: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var breathe = false

    var body: some View {
        VStack(spacing: 18) {
            ModulaConnectMark(size: 76)
                .scaleEffect(breathe ? 1.04 : 1)
                .animation(reduceMotion ? nil : .easeInOut(duration: 1.1).repeatForever(autoreverses: true), value: breathe)
            VStack(spacing: 4) {
                (Text("modula ").font(.title2) + Text("Connect").font(.title2.weight(.heavy)))
                Text("Your number. Your way.").font(.subheadline).foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.regularMaterial)
        .onAppear { breathe = true }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Opening modula Connect")
        .accessibilityAddTraits(.updatesFrequently)
        .accessibilityIdentifier("module.host.loading")
    }
}

/// "Want a real phone number?" promo into Connect (Modula Number sheet, Calls).
struct ConnectPromoCard: View {
    @Environment(AppEnvironment.self) private var app
    var onOpen: (() -> Void)? = nil

    var body: some View {
        Button {
            HapticEngine.shared.play(.selection)
            onOpen?()
            app.navigation.open(.module(ConnectPreview.moduleID, localPath: nil))
        } label: {
            HStack(spacing: 14) {
                ModulaConnectMark(size: 44)
                VStack(alignment: .leading, spacing: 3) {
                    // Honest preview (2026-12-17 video): Connect is a
                    // bundled mock-data module, nothing is purchasable
                    // or provisioned, so the card must not claim it
                    // gives anyone a number.
                    Text("modula Connect preview").font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                    Text("A look at phone numbers inside modula. No numbers are available yet.")
                        .font(.footnote).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(14)
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(ModulaPressStyle(scale: 0.98, haptic: nil))
        .modulaGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous), interactive: true)
        .modulaAppear(delay: 0.08)
        .accessibilityIdentifier("connect.promo")
    }
}

// MARK: - Calls personal (local) data: labels, birthday, notes, preferred kind, speed dial,
// blocked callers, quiet hours, ringtone. Everything here stays on this iPhone.

struct CallsContactExtras: Codable, Equatable {
    var labels: [String] = []
    var birthday: Date?
    var notes = ""
    var prefersVideo = false
}

@MainActor @Observable
final class CallsPersonalStore {
    static let shared = CallsPersonalStore()
    static let builtInLabels = ["Family", "Friends", "Work", "Close friends"]
    private static let key = "calls.personal.v1"

    struct Ringtone: Identifiable, Hashable {
        let id: String
        let title: String
        let soundID: UInt32?
    }
    static let ringtones: [Ringtone] = [
        Ringtone(id: "default", title: "iPhone ringtone", soundID: nil),
        Ringtone(id: "anticipate", title: "Anticipate", soundID: 1020),
        Ringtone(id: "bloom", title: "Bloom", soundID: 1021),
        Ringtone(id: "calypso", title: "Calypso", soundID: 1022),
        Ringtone(id: "descent", title: "Descent", soundID: 1024),
        Ringtone(id: "fanfare", title: "Fanfare", soundID: 1025),
        Ringtone(id: "ladder", title: "Ladder", soundID: 1026),
        Ringtone(id: "minuet", title: "Minuet", soundID: 1027),
        Ringtone(id: "noir", title: "Noir", soundID: 1029),
        Ringtone(id: "spell", title: "Spell", soundID: 1031),
        Ringtone(id: "telegraph", title: "Telegraph", soundID: 1033),
        Ringtone(id: "tiptoes", title: "Tiptoes", soundID: 1034),
    ]

    private struct Snapshot: Codable {
        var extras: [String: CallsContactExtras] = [:]
        var customLabels: [String] = []
        var speedDial: [String: String] = [:]
        var speedDialNames: [String: String] = [:]
        var blocked: [String: String] = [:]
        var quietEnabled = false
        var quietStart = 22 * 60
        var quietEnd = 7 * 60
        var quietAllowFavourites = true
        var ringtone = "default"
        var defaultVideo = false
    }

    private var state: Snapshot { didSet { save() } }

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode(Snapshot.self, from: data) {
            state = saved
        } else {
            state = Snapshot()
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(state) { UserDefaults.standard.set(data, forKey: Self.key) }
    }

    // Per-contact extras
    func extras(_ contactID: String) -> CallsContactExtras { state.extras[contactID] ?? CallsContactExtras() }
    func setExtras(_ value: CallsContactExtras, for contactID: String) {
        state.extras[contactID] = value == CallsContactExtras() ? nil : value
    }
    var allLabels: [String] { Self.builtInLabels + state.customLabels.filter { !Self.builtInLabels.contains($0) } }
    /// Labels someone actually uses (for the Contacts filter rail).
    var usedLabels: [String] {
        let used = Set(state.extras.values.flatMap(\.labels))
        return allLabels.filter { used.contains($0) }
    }
    func addLabel(_ name: String) {
        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, !allLabels.contains(clean) else { return }
        state.customLabels.append(clean)
    }
    func preferredKind(_ contactID: String) -> CallMediaKind {
        if let e = state.extras[contactID] { return e.prefersVideo ? .video : .audio }
        return state.defaultVideo ? .video : .audio
    }
    /// Birthdays within the next `days` days (month/day match, any year).
    func upcomingBirthday(_ contactID: String, within days: Int = 7) -> Int? {
        guard let date = state.extras[contactID]?.birthday else { return nil }
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        var parts = cal.dateComponents([.month, .day], from: date)
        parts.year = cal.component(.year, from: today)
        guard var next = cal.date(from: parts) else { return nil }
        if next < today, let bumped = cal.date(byAdding: .year, value: 1, to: next) { next = bumped }
        let delta = cal.dateComponents([.day], from: today, to: next).day ?? 999
        return delta <= days ? delta : nil
    }

    // Default call type
    var defaultVideo: Bool { get { state.defaultVideo } set { state.defaultVideo = newValue } }

    // Speed dial (keypad 1–9)
    func speedDial(_ digit: String) -> (id: String, name: String)? {
        guard let id = state.speedDial[digit] else { return nil }
        return (id, state.speedDialNames[digit] ?? id)
    }
    func setSpeedDial(_ digit: String, contact: CallsContact?) {
        state.speedDial[digit] = contact?.id
        state.speedDialNames[digit] = contact?.name
    }
    var speedDialDigits: [String] { (1...9).map(String.init).filter { state.speedDial[$0] != nil } }

    // Blocked callers (local: their calls never ring this iPhone)
    struct BlockedCaller: Identifiable, Hashable { let id: String; let name: String }
    var blocked: [BlockedCaller] {
        state.blocked.map { BlockedCaller(id: $0.key, name: $0.value) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
    func isBlocked(handle: String, id: String) -> Bool {
        state.blocked[CallsDirectory.key(handle: handle, id: id)] != nil
    }
    func setBlocked(_ blocked: Bool, contact: CallsContact) {
        state.blocked[contact.id] = blocked ? contact.name : nil
    }
    func unblock(_ key: String) { state.blocked[key] = nil }

    // Quiet hours (Do Not Disturb for calls)
    var quietEnabled: Bool { get { state.quietEnabled } set { state.quietEnabled = newValue } }
    var quietAllowFavourites: Bool { get { state.quietAllowFavourites } set { state.quietAllowFavourites = newValue } }
    var quietStart: Date {
        get { Self.date(minutes: state.quietStart) }
        set { state.quietStart = Self.minutes(newValue) }
    }
    var quietEnd: Date {
        get { Self.date(minutes: state.quietEnd) }
        set { state.quietEnd = Self.minutes(newValue) }
    }
    private static func date(minutes: Int) -> Date {
        Calendar.current.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: Date()) ?? Date()
    }
    private static func minutes(_ date: Date) -> Int {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        return (c.hour ?? 0) * 60 + (c.minute ?? 0)
    }
    func inQuietHours(_ now: Date = Date()) -> Bool {
        guard state.quietEnabled else { return false }
        let m = Self.minutes(now)
        let s = state.quietStart, e = state.quietEnd
        if s == e { return true }
        return s < e ? (m >= s && m < e) : (m >= s || m < e)
    }

    /// Incoming call screening (blocked callers, quiet hours with optional favourites through).
    func silences(handle: String, id: String, conversationID: String, isFavourite: Bool) -> Bool {
        if isBlocked(handle: handle, id: id) { return true }
        if inQuietHours() { return !(state.quietAllowFavourites && isFavourite) }
        return false
    }

    // Ringtone (preview + choice; CallKit uses the iPhone ringtone until Modula ships sound files)
    var ringtone: String { get { state.ringtone } set { state.ringtone = newValue } }
    static func preview(_ tone: Ringtone) {
        if let id = tone.soundID { AudioServicesPlaySystemSound(id) } else { AudioServicesPlaySystemSound(1007) }
    }
}

/// Calls screens: soft top edge only. No bottom scroll-edge effect, so nothing draws a band
/// behind the floating switcher (t232u).
private struct CallsScrollEdges: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content
                .scrollEdgeEffectStyle(.soft, for: .top)
                .scrollEdgeEffectHidden(true, for: .bottom)
        } else {
            content
        }
    }
}

private extension View {
    /// Stats card / Frequent strip as plain, separator-free rows at the top of the Recents list.
    func recentsSummaryRow() -> some View {
        self
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.vertical, 3)
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }
}

/// Recents › stats: calls this week, talk time, missed, most called (from history on this iPhone).
struct CallsStatsCard: View {
    let records: [CallRecord]

    var body: some View {
        let weekAgo = Date().addingTimeInterval(-7 * 86_400)
        let week = records.filter { $0.createdAt >= weekAgo }
        let talkMs = week.compactMap(\.durationMs).reduce(0, +)
        let missed = week.filter { CallCopy.isMissed($0) }.count
        let top = Dictionary(grouping: week, by: { $0.other.name }).max { $0.value.count < $1.value.count }
        HStack(spacing: 0) {
            stat("\(week.count)", week.count == 1 ? "call this week" : "calls this week")
            divider
            stat(Self.talk(talkMs), "talk time")
            divider
            stat("\(missed)", "missed")
            if let top, top.value.count > 1 {
                divider
                stat(top.key, "most called")
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 6)
        .modulaGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: false)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("calls.recents.stats")
    }

    private var divider: some View { Rectangle().fill(Color.primary.opacity(0.1)).frame(width: 1, height: 30) }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 2) {
            Text(value).font(.headline).foregroundStyle(.primary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Text(label).font(.caption2).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
    }

    static func talk(_ ms: Int) -> String {
        let minutes = ms / 60_000
        if minutes < 1 { return ms > 0 ? "<1m" : "0m" }
        return minutes >= 60 ? "\(minutes / 60)h \(minutes % 60)m" : "\(minutes)m"
    }
}

/// Contacts › "Recently called": avatars of the last people you called, one tap to call again.
struct CallsRecentlyCalledRow: View {
    let contacts: [CallsContact]
    @Environment(AppEnvironment.self) private var app

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 14) {
                ForEach(contacts) { contact in
                    Button {
                        CallsActions.call(contact, kind: CallsPersonalStore.shared.preferredKind(contact.id), app: app)
                    } label: {
                        VStack(spacing: 6) {
                            ModulaAvatar(initials: contact.initials, url: contact.avatarURL, size: 52, name: contact.name)
                            Text(contact.name.split(separator: " ").first.map(String.init) ?? contact.name)
                                .font(.caption2.weight(.medium)).foregroundStyle(.primary)
                                .fixedSize()
                        }
                        .frame(minWidth: 60)
                    }
                    .buttonStyle(ModulaPressStyle(scale: 0.94, haptic: nil))
                    .contextMenu { CallsContactMenu(contact: contact) }
                    .accessibilityLabel("Call \(contact.name)")
                }
            }
            .padding(.horizontal, ModulaLayout.contentInset)
            .padding(.vertical, 4)
        }
        .modulaHorizontalRail()
        .accessibilityIdentifier("calls.contacts.recent")
    }

    /// Unique people from recents, newest first, matched to contacts.
    @MainActor static func people(_ app: AppEnvironment, limit: Int = 10) -> [CallsContact] {
        let all = CallsDirectory.all(app)
        var seen = Set<String>()
        var out: [CallsContact] = []
        for record in app.calls.recents where out.count < limit {
            guard let c = all.first(where: { $0.conversationID == record.conversationID || $0.personID == record.other.id }),
                  !seen.contains(c.id) else { continue }
            seen.insert(c.id)
            out.append(c)
        }
        return out
    }
}

/// Contact card › local details: labels, birthday, notes, preferred call type, block calls.
struct CallsContactExtrasSection: View {
    let contact: CallsContact
    @State private var extras = CallsContactExtras()
    @State private var newLabel = ""
    @State private var addingLabel = false
    @State private var hasBirthday = false

    private var store: CallsPersonalStore { .shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("On this iPhone").font(.footnote.weight(.semibold)).foregroundStyle(.secondary).padding(.leading, 4)
            VStack(alignment: .leading, spacing: 12) {
                labelsRow
                Divider()
                HStack {
                    Text("Default call")
                    Spacer()
                    ModulaSegmentedControl("Default call", selection: $extras.prefersVideo,
                                           segments: [(false, "Voice"), (true, "Video")], compact: true)
                        .fixedSize()
                }
                Divider()
                Toggle("Birthday", isOn: $hasBirthday)
                if hasBirthday {
                    DatePicker("Date", selection: Binding(get: { extras.birthday ?? Date() }, set: { extras.birthday = $0 }),
                               displayedComponents: .date)
                        .datePickerStyle(.compact)
                        .tint(.primary)
                }
                Divider()
                TextField("Notes", text: $extras.notes, axis: .vertical)
                    .lineLimit(2...6)
                Divider()
                Toggle("Block calls from \(contact.name)", isOn: Binding(
                    get: { store.isBlocked(handle: contact.handle, id: contact.personID) },
                    set: { store.setBlocked($0, contact: contact) }
                ))
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .modulaGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: false)
            Text("Labels, birthday, notes and call blocking stay on this iPhone.")
                .font(.caption).foregroundStyle(.secondary).padding(.leading, 4)
        }
        .onAppear {
            extras = store.extras(contact.id)
            if extras.labels.isEmpty, extras == CallsContactExtras() { extras.prefersVideo = store.defaultVideo }
            hasBirthday = extras.birthday != nil
        }
        .onChange(of: extras) { _, value in store.setExtras(value, for: contact.id) }
        .onChange(of: hasBirthday) { _, on in
            if !on { extras.birthday = nil } else if extras.birthday == nil { extras.birthday = Date() }
        }
        .alert("New label", isPresented: $addingLabel) {
            TextField("Label", text: $newLabel)
            Button("Add") {
                store.addLabel(newLabel)
                let clean = newLabel.trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty, !extras.labels.contains(clean) { extras.labels.append(clean) }
                newLabel = ""
            }
            Button("Cancel", role: .cancel) { newLabel = "" }
        }
        .accessibilityIdentifier("calls.contact.extras")
    }

    private var labelsRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Labels")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(store.allLabels, id: \.self) { label in
                        let on = extras.labels.contains(label)
                        Button {
                            HapticEngine.shared.play(.selection)
                            if on { extras.labels.removeAll { $0 == label } } else { extras.labels.append(label) }
                        } label: {
                            Text(label).font(.subheadline.weight(.semibold))
                                .foregroundStyle(on ? Color.modulaOnPrimary : Color.primary)
                                .padding(.horizontal, 12).frame(minHeight: 32)
                                .background { if on { Capsule().fill(Color.modulaPrimaryFill) } }
                                .fixedSize()
                        }
                        .buttonStyle(.plain)
                        .modulaGlass(in: Capsule(), interactive: true)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                    Button { addingLabel = true } label: {
                        Image(systemName: "plus").font(.subheadline.weight(.bold)).foregroundStyle(.primary)
                            .frame(width: 32, height: 32).frame(minWidth: 44, minHeight: 44).contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .modulaGlass(in: Circle(), interactive: true)
                    .accessibilityLabel("New label")
                }
                .padding(.vertical, 2)
            }
        }
    }
}

/// Keypad › hold 1–9 on an empty key: choose who that number calls.
struct CallsSpeedDialPicker: View {
    let digit: String
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        let needle = query.lowercased()
        let people = CallsDirectory.all(app).filter { needle.isEmpty || $0.name.lowercased().contains(needle) || $0.handle.lowercased().hasPrefix(needle) }
        NavigationStack {
            List {
                if CallsPersonalStore.shared.speedDial(digit) != nil {
                    Button("Clear speed dial \(digit)", systemImage: "xmark.circle") {
                        CallsPersonalStore.shared.setSpeedDial(digit, contact: nil)
                        dismiss()
                    }
                    .foregroundStyle(.primary)
                    .listRowBackground(Color.clear)
                }
                ForEach(people) { contact in
                    Button {
                        CallsPersonalStore.shared.setSpeedDial(digit, contact: contact)
                        app.navigation.flash("Hold \(digit) to call \(contact.name)", symbol: "star")
                        dismiss()
                    } label: {
                        HStack(spacing: 12) {
                            ModulaAvatar(initials: contact.initials, url: contact.avatarURL, size: 36, name: contact.name)
                            Text(contact.name).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                    }
                    .listRowBackground(Color.clear)
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .searchable(text: $query, prompt: "Search name or @handle")
            .navigationTitle("Speed dial \(digit)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { MessagesDoneButton { dismiss() } } }
        }
    }
}

/// Settings › Appearance › Calls preferences row.
struct CallsPreferencesRow: View {
    @State private var open = false

    var body: some View {
        Button { open = true } label: {
            HStack(spacing: 12) {
                Image(systemName: "phone.badge.checkmark").font(.body.weight(.semibold)).frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Calls").font(.body.weight(.semibold))
                    Text("Default call, quiet hours, blocked callers, ringtone, speed dial")
                        .font(.footnote).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .foregroundStyle(.primary)
            .padding(14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modulaGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous), interactive: true)
        .sheet(isPresented: $open) {
            Group {
                // Shared-sheet step 5.
                ModulaSheet(sizing: .form) {
                    CallsPreferencesSheet()
                }
            }
            .modulaSheetStyle()
        }
        .accessibilityIdentifier("settings.calls.preferences")
    }
}

struct CallsPreferencesSheet: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var pickingBlock = false
    @State private var speedDigit: SpeedDigit?
    @AppStorage(CallPictureInPicturePreference.key) private var autoPictureInPicture = true

    struct SpeedDigit: Identifiable { let id: String }

    var body: some View {
        @Bindable var store = CallsPersonalStore.shared
        NavigationStack {
            List {
                Section {
                    HStack {
                        Text("Default call")
                        Spacer()
                        ModulaSegmentedControl("Default call", selection: $store.defaultVideo,
                                               segments: [(false, "Voice"), (true, "Video")], compact: true)
                            .fixedSize()
                    }
                    .listRowBackground(CallsRowGlass())
                } footer: {
                    Text("Used by swipe-to-call, Recently called and speed dial. Each contact can override it.")
                }

                Section {
                    Toggle("Picture in Picture when you leave modula", isOn: $autoPictureInPicture)
                        .tint(.accentColor)
                        .listRowBackground(CallsRowGlass())
                } footer: {
                    Text("During a video call, going home keeps the other person on screen in a floating window. You can always pop it out yourself with Pop out.")
                }

                Section {
                    Toggle("Quiet hours", isOn: $store.quietEnabled)
                        .listRowBackground(CallsRowGlass())
                    if store.quietEnabled {
                        DatePicker("From", selection: $store.quietStart, displayedComponents: .hourAndMinute).tint(.primary)
                            .listRowBackground(CallsRowGlass())
                        DatePicker("Until", selection: $store.quietEnd, displayedComponents: .hourAndMinute).tint(.primary)
                            .listRowBackground(CallsRowGlass())
                        Toggle("Allow Favourites", isOn: $store.quietAllowFavourites)
                            .listRowBackground(CallsRowGlass())
                    }
                } header: {
                    Text("Do Not Disturb")
                } footer: {
                    Text(store.inQuietHours() ? "Quiet now: incoming modula calls won't ring." : "Incoming modula calls won't ring during these hours; they show in Recents as missed.")
                }

                Section {
                    ForEach(store.blocked) { entry in
                        HStack {
                            Text(entry.name).fixedSize(horizontal: false, vertical: true)
                            Spacer()
                            Button("Unblock") { store.unblock(entry.id) }
                                .font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                                .buttonStyle(.borderless)
                        }
                        .listRowBackground(CallsRowGlass())
                    }
                    Button { pickingBlock = true } label: { Label("Block a caller…", systemImage: "hand.raised") }
                        .foregroundStyle(.primary)
                        .listRowBackground(CallsRowGlass())
                } header: {
                    Text("Blocked callers")
                } footer: {
                    Text("Their modula calls never ring this iPhone. They can still message you; block them in Chats to stop that too.")
                }

                Section {
                    ForEach(CallsPersonalStore.ringtones) { tone in
                        Button {
                            store.ringtone = tone.id
                            CallsPersonalStore.preview(tone)
                            HapticEngine.shared.play(.selection)
                        } label: {
                            HStack {
                                Text(tone.title).foregroundStyle(.primary)
                                Spacer()
                                if store.ringtone == tone.id { Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(.primary) }
                            }
                        }
                        .listRowBackground(CallsRowGlass())
                    }
                } header: {
                    Text("Ringtone")
                } footer: {
                    Text("Tap to preview. Calls that arrive while modula is closed use your iPhone ringtone for now.")
                }

                Section {
                    ForEach((1...9).map(String.init), id: \.self) { digit in
                        Button { speedDigit = SpeedDigit(id: digit) } label: {
                            HStack {
                                Text(digit).font(.body.weight(.semibold).monospacedDigit()).frame(width: 24)
                                Text(store.speedDial(digit)?.name ?? "Not set")
                                    .foregroundStyle(store.speedDial(digit) == nil ? Color.secondary : Color.primary)
                                Spacer()
                                Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary)
                            }
                            .foregroundStyle(.primary)
                        }
                        .listRowBackground(CallsRowGlass())
                    }
                } header: {
                    Text("Speed dial")
                } footer: {
                    Text("On the keypad, touch and hold a number to call that person.")
                }
            }
            .scrollContentBackground(.hidden)
            .navigationTitle("Calls")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { MessagesDoneButton { dismiss() } } }
            .sheet(isPresented: $pickingBlock) {
                Group {
                    // Shared-sheet step 5.
                    ModulaSheet(sizing: .form) {
                        CallsBlockPicker()
                    }
                }
                .modulaSheetStyle()
            }
            .sheet(item: $speedDigit) { item in 
                Group {
                    // Shared-sheet step 5.
                    ModulaSheet(sizing: .form) {
                        CallsSpeedDialPicker(digit: item.id)
                    }
                }
                .modulaSheetStyle()
            }
        }
        .accessibilityIdentifier("calls.preferences")
    }
}

private struct CallsBlockPicker: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        let needle = query.lowercased()
        let store = CallsPersonalStore.shared
        let people = CallsDirectory.all(app).filter {
            !store.isBlocked(handle: $0.handle, id: $0.personID) && (needle.isEmpty || $0.name.lowercased().contains(needle) || $0.handle.lowercased().hasPrefix(needle))
        }
        NavigationStack {
            List(people) { contact in
                Button {
                    store.setBlocked(true, contact: contact)
                    app.navigation.flash("Calls from \(contact.name) blocked", symbol: "hand.raised")
                    dismiss()
                } label: {
                    HStack(spacing: 12) {
                        ModulaAvatar(initials: contact.initials, url: contact.avatarURL, size: 36, name: contact.name)
                        Text(contact.name).foregroundStyle(.primary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .listRowBackground(Color.clear)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .searchable(text: $query, prompt: "Search name or @handle")
            .navigationTitle("Block a caller")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { MessagesDoneButton { dismiss() } } }
        }
    }
}

/// Glass list-row background for Calls lists and sheets.
struct CallsRowGlass: View {
    var body: some View { Color.clear.modulaGlass(in: Rectangle(), interactive: false) }
}

// MARK: - Modula Number (in-app number people can use to reach you; not a phone number)

@MainActor @Observable
final class ModulaNumberStore {
    static let shared = ModulaNumberStore()
    private static let key = "modula.number.v1"

    enum Reach: String, Codable, CaseIterable, Identifiable {
        case everyone, withSecret, followers, contacts, nobody
        var id: Self { self }
        var title: String {
            switch self {
            case .everyone: "Everyone with my number"
            case .withSecret: "Only with number + secret"
            case .followers: "People who follow me"
            case .contacts: "My contacts only"
            case .nobody: "Nobody"
            }
        }
        var symbol: String {
            switch self {
            case .everyone: "globe"
            case .withSecret: "key"
            case .followers: "person.2"
            case .contacts: "person.crop.circle"
            case .nobody: "nosign"
            }
        }
    }

    enum SecretKind: String, Codable, CaseIterable, Identifiable {
        case phrase, code
        var id: Self { self }
        var title: String { self == .phrase ? "Phrase" : "Code" }
    }

    struct Temporary: Codable, Identifiable, Hashable {
        var id = UUID().uuidString
        var number: String
        var label: String
        var created = Date()
        var expires: Date?
        var usesLeft: Int?
        var maxUses: Int?
        /// 0…1 left (time for expiring numbers, uses for counted ones) for the countdown ring.
        func remaining(at now: Date = Date()) -> Double {
            if let expires {
                let total = expires.timeIntervalSince(created)
                return total > 0 ? max(0, min(1, expires.timeIntervalSince(now) / total)) : 0
            }
            if let usesLeft, let maxUses, maxUses > 0 { return max(0, min(1, Double(usesLeft) / Double(maxUses))) }
            return 1
        }
        var isActive: Bool {
            if let expires, expires < Date() { return false }
            if let usesLeft, usesLeft <= 0 { return false }
            return true
        }
        var status: String {
            if !isActive { return "Expired" }
            if let usesLeft { return usesLeft == 1 ? "1 use left" : "\(usesLeft) uses left" }
            if let expires { return "Expires " + expires.formatted(.relative(presentation: .named)) }
            return "Active"
        }
    }

    struct Visit: Codable, Identifiable, Hashable {
        var id = UUID().uuidString
        var name: String
        var handle: String
        var kind: String
        var date = Date()
    }

    private struct Snapshot: Codable {
        var number = ModulaNumberStore.generate()
        var enabled = true
        var hidden = false
        var reach: Reach = .everyone
        var secretKind: SecretKind = .phrase
        var secret = ""
        var allowChat = true
        var allowVoice = true
        var allowVideo = true
        var numberOnlyToRequests = true
        var temporaries: [Temporary] = []
        var visits: [Visit] = []
    }

    private var state: Snapshot { didSet { save() } }

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode(Snapshot.self, from: data) {
            state = saved
        } else {
            state = Snapshot()
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(state) { UserDefaults.standard.set(data, forKey: Self.key) }
    }

    nonisolated static func generate() -> String {
        var digits = String(Int.random(in: 1...9))
        for _ in 0..<7 { digits += String(Int.random(in: 0...9)) }
        return digits
    }

    nonisolated static func grouped(_ number: String) -> String {
        guard number.count == 8 else { return CallsKeypadFormat.format(number) }
        return String(number.prefix(4)) + " " + String(number.suffix(4))
    }

    var number: String { state.number }
    var enabled: Bool { get { state.enabled } set { state.enabled = newValue } }
    var hidden: Bool { get { state.hidden } set { state.hidden = newValue } }
    var reach: Reach { get { state.reach } set { state.reach = newValue } }
    var secretKind: SecretKind { get { state.secretKind } set { state.secretKind = newValue } }
    var secret: String { get { state.secret } set { state.secret = newValue } }
    var allowChat: Bool { get { state.allowChat } set { state.allowChat = newValue } }
    var allowVoice: Bool { get { state.allowVoice } set { state.allowVoice = newValue } }
    var allowVideo: Bool { get { state.allowVideo } set { state.allowVideo = newValue } }
    var numberOnlyToRequests: Bool { get { state.numberOnlyToRequests } set { state.numberOnlyToRequests = newValue } }
    var temporaries: [Temporary] { state.temporaries }
    var visits: [Visit] { state.visits }

    var secretIsValid: Bool {
        switch state.secretKind {
        case .phrase: return state.secret.trimmingCharacters(in: .whitespaces).count >= 3
        case .code: return (4...6).contains(state.secret.count) && state.secret.allSatisfy(\.isNumber)
        }
    }

    /// Digits (and a leading +) only, percent-safe: a number typed with spaces, brackets or letters can never
    /// crash the share sheet / QR code with a nil URL.
    var shareLink: URL { Self.shareLink(for: state.number) }

    nonisolated static func shareLink(for number: String) -> URL {
        ModulaShareLink.modulaNumber(number)
    }

    func regenerate() {
        adopt(Self.generate())
    }

    /// Switch to a specific new number (the Refresh sheet previews it first).
    func adopt(_ number: String) {
        state.number = number
        state.visits = []
    }

    func addTemporary(label: String, expires: TimeInterval?, uses: Int?) {
        let temp = Temporary(number: Self.generate(), label: label,
                             expires: expires.map { Date().addingTimeInterval($0) }, usesLeft: uses, maxUses: uses)
        state.temporaries.insert(temp, at: 0)
    }

    func removeTemporary(_ id: String) { state.temporaries.removeAll { $0.id == id } }
    func clearExpired() { state.temporaries.removeAll { !$0.isActive } }
}

/// Settings › Appearance › Modula Number row.
struct ModulaNumberSettingsRow: View {
    @State private var open = false

    var body: some View {
        let store = ModulaNumberStore.shared
        Button { open = true } label: {
            HStack(spacing: 12) {
                Image(systemName: "circle.grid.3x3").font(.body.weight(.semibold)).frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text("modula Number").font(.body.weight(.semibold))
                    Text(store.enabled ? ModulaNumberStore.grouped(store.number) + " · " + store.reach.title : "Off")
                        .font(.footnote.monospacedDigit()).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .foregroundStyle(.primary)
            .padding(14)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .modulaGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous), interactive: true)
        .sheet(isPresented: $open) {
            Group {
                // Shared-sheet step 5.
                ModulaSheet(sizing: .full) {
                    ModulaNumberSheet()
                }
            }
            .modulaSheetStyle()
        }
        .accessibilityIdentifier("settings.modulaNumber")
    }
}

/// "Modula Number" sheet (Calls › My card, Settings, inbox menu). One self-contained layout:
/// a ScrollView of glass cards, so it never inherits the presenter's List style (from Calls it
/// was presented inside a `.plain` List and its own List rendered edge to edge). Local preview
/// until the server declares number support (`calls.callIDs`); see CALLS-BACKEND.md.
struct ModulaNumberSheet: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var heroScheme
    private var heroScrim: Color { heroScheme == .dark ? Color(hex: "#05040C") : Color(hex: "#F6F5FB") }
    @State private var refreshing = false
    @State private var confirmBlockRefresh = false
    @State private var showsQR = false
    @State private var copied = false
    @State private var shareBounce = 0
    @State private var shareItem: ShareSheetItem?
    @State private var qrBounce = 0
    @State private var revealSecret = false
    @State private var glow = false

    static let margin: CGFloat = 20
    private var isPreview: Bool { !app.calls.capabilities.callIDs }

    /// A preview number is generated on this device and reaches
    /// nobody, so nothing hands it out: no Copy, no Share, no QR, and
    /// no temporary-number copy either. One decision, every door.
    static func canExport(isPreview: Bool) -> Bool { !isPreview }
    private var canExport: Bool { Self.canExport(isPreview: isPreview) }
    private var store: ModulaNumberStore { .shared }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    hero
                    actionRow
                    ModulaNumberCard(footer: "Hidden: your number isn't shown on your identity or in calls. People who already have it can still reach you by your rules below.") {
                        toggleRow("Enabled", isOn: Binding(get: { store.enabled }, set: { v in animate { store.enabled = v } }))
                        ModulaNumberDivider()
                        toggleRow("Hide number from others", isOn: Binding(get: { store.hidden }, set: { v in animate { store.hidden = v } }))
                    }
                    if store.enabled {
                        Group {
                            reachSection
                            allowSection
                            temporarySection
                            safetySection
                            activitySection
                        }
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                    ConnectPromoCard { dismiss() }
                }
                .padding(.horizontal, Self.margin)
                .padding(.top, 8)
                .padding(.bottom, 32)
            }
            .scrollContentBackground(.hidden)
            .navigationTitle("modula Number")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button { dismiss() } label: {
                        Text("Done").font(.body.weight(.semibold)).foregroundStyle(.primary)
                            .padding(.horizontal, 14).frame(minHeight: 34)
                            .modulaGlass(in: Capsule(), interactive: true)
                    }
                    .buttonStyle(.plain)
                }
            }
            .sheet(isPresented: $refreshing) {
                    // Shared-sheet step 5.
                    ModulaSheet(sizing: .card) {
                    ModulaNumberRefreshSheet(old: store.number) { new in
                        refreshing = false
                        adopt(new)
                    }
                    }
                .modulaSheetStyle()
            }
            .confirmationDialog("Block everyone who used your number and get a new one?", isPresented: $confirmBlockRefresh, titleVisibility: .visible) {
                Button("Block & Get New Number", role: .destructive) {
                    adopt(ModulaNumberStore.generate())
                    app.navigation.flash("Old number retired", symbol: "hand.raised")
                }
            } message: { Text("Anyone who only had your old number can't reach you any more.") }
            .sheet(isPresented: $showsQR) {
                Group {
                    // Shared-sheet step 5.
                    ModulaSheet(sizing: .form) {
                        qrSheet
                    }
                }
                .modulaSheetStyle()
            }
        }
        // Self-contained: never pick up a List/Form style or tint from whoever presented it.
        .listStyle(.insetGrouped)
        .accessibilityIdentifier("modulaNumber.sheet")
    }

    private func animate(_ change: () -> Void) {
        if reduceMotion { change() } else { withAnimation(.snappy(duration: 0.3)) { change() } }
    }

    private func adopt(_ number: String) {
        animate { store.adopt(number) }
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(reduceMotion ? 50 : 650))
            HapticEngine.shared.play(.success)
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.25)) { glow = true }
            try? await Task.sleep(for: .milliseconds(700))
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.6)) { glow = false }
        }
        app.navigation.flash("New number: \(ModulaNumberStore.grouped(number))", symbol: "arrow.clockwise")
    }

    // MARK: Hero

    private var hero: some View {
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        return VStack(spacing: 14) {
            HStack(spacing: 6) {
                statusPill(store.enabled ? "Enabled" : "Off", store.enabled ? "checkmark.circle.fill" : "pause.circle")
                if store.hidden { statusPill("Hidden", "eye.slash").transition(.scale.combined(with: .opacity)) }
                if isPreview { statusPill("Preview", "sparkles") }
            }
            ModulaNumberDigits(number: store.number, hidden: store.hidden, dimmed: !store.enabled, glow: glow)
            Text("Share it instead of your handle. It's a modula number for chats and calls, not a phone number.")
                .font(.footnote).foregroundStyle(.primary.opacity(0.78)).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 24)
        .padding(.horizontal, 18)
        .frame(maxWidth: .infinity)
        .background {
            ZStack {
                SpectralRibbonsView(accent: app.appearance.liveAccent, intensity: 0.75)
                // Legibility band behind the digits and caption (soft, no hard edge).
                LinearGradient(stops: [.init(color: .clear, location: 0),
                                       .init(color: heroScrim.opacity(0.55), location: 0.32),
                                       .init(color: heroScrim.opacity(0.6), location: 0.78),
                                       .init(color: .clear, location: 1)],
                               startPoint: .top, endPoint: .bottom)
            }
            .clipShape(shape)
            .accessibilityHidden(true)
        }
        .modulaGlass(in: shape, interactive: false)
        .clipShape(shape)
    }

    private func statusPill(_ title: String, _ symbol: String) -> some View {
        Label(title, systemImage: symbol)
            .font(.caption.weight(.bold))
            .labelStyle(.titleAndIcon)
            .padding(.horizontal, 10).frame(minHeight: 26)
            .fixedSize()
            .modulaGlass(in: Capsule(), interactive: false)
    }

    // MARK: Actions (4 equal glass buttons)

    private var actionRow: some View {
        HStack(spacing: 10) {
            actionButton(copied ? "Copied" : "Copy", copied ? "checkmark" : "doc.on.doc", bounce: 0) {
                guard canExport else { return }
                UIPasteboard.general.string = store.number
                app.navigation.flash("Number copied", symbol: "doc.on.doc")
                withAnimation(reduceMotion ? nil : .snappy) { copied = true }
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(1.6))
                    withAnimation(reduceMotion ? nil : .snappy) { copied = false }
                }
            }
            .disabled(!canExport)
            .opacity(canExport ? 1 : 0.45)
            Button {
                guard canExport else { return }
                shareBounce += 1
                shareItem = ShareSheetItem(.content(.init(
                    kind: .link, title: "My modula Number",
                    subtitle: ModulaNumberStore.grouped(store.number),
                    url: store.shareLink, access: .link)))
            } label: {
                actionLabel("Share", "square.and.arrow.up", bounce: shareBounce)
            }
            .buttonStyle(ModulaPressStyle(scale: 0.95, haptic: .selection))
            .disabled(!canExport)
            .opacity(canExport ? 1 : 0.45)
            .modulaGlass(in: RoundedRectangle(cornerRadius: 18, style: .continuous), interactive: true)
            actionButton("QR", "qrcode", bounce: qrBounce) {
                guard canExport else { return }
                qrBounce += 1
                showsQR = true
            }
            .disabled(!canExport)
            .opacity(canExport ? 1 : 0.45)
            actionButton("Refresh", "arrow.clockwise", bounce: 0) { refreshing = true }
        }
        .disabled(!store.enabled)
        .opacity(store.enabled ? 1 : 0.45)
        .modulaShareSheet(item: $shareItem)
    }

    private func actionLabel(_ title: String, _ symbol: String, bounce: Int) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .symbolEffect(.bounce, value: bounce)
                .frame(height: 22)
            Text(title).font(.caption.weight(.semibold)).fixedSize()
                .contentTransition(.opacity)
        }
        .foregroundStyle(.primary)
        .frame(maxWidth: .infinity, minHeight: 66)
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func actionButton(_ title: String, _ symbol: String, bounce: Int, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { actionLabel(title, symbol, bounce: bounce) }
            .buttonStyle(ModulaPressStyle(scale: 0.95, haptic: .selection))
            .modulaGlass(in: RoundedRectangle(cornerRadius: 18, style: .continuous), interactive: true)
            .accessibilityLabel(title)
    }

    private func toggleRow(_ title: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            Text(title).fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 50)
    }

    // MARK: Sections

    private var reachSection: some View {
        ModulaNumberCard(header: "Who can reach me", footer: reachFooter) {
            ForEach(Array(ModulaNumberStore.Reach.allCases.enumerated()), id: \.element) { index, option in
                if index > 0 { ModulaNumberDivider() }
                let on = store.reach == option
                Button {
                    HapticEngine.shared.play(.selection)
                    animate { store.reach = option }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: option.symbol).font(.body).frame(width: 24)
                        Text(option.title).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        if on {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.body.weight(.semibold))
                                .foregroundStyle(app.appearance.liveAccent)
                                .transition(.scale(scale: 0.4).combined(with: .opacity))
                        }
                    }
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 50)
                    .background { if on { Color.primary.opacity(0.06) } }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
            if store.reach == .withSecret {
                ModulaNumberDivider()
                secretEditor
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private var reachFooter: String {
        guard store.reach == .withSecret else { return "Applies to anyone who finds you by number." }
        return "People need your number and this secret to start a chat or call."
    }

    @ViewBuilder private var secretEditor: some View {
        @Bindable var model = ModulaNumberStore.shared
        VStack(alignment: .leading, spacing: 10) {
            ModulaSegmentedControl("Secret type", selection: Binding(get: { model.secretKind }, set: { v in animate { model.secretKind = v; model.secret = "" } }),
                                   segments: ModulaNumberStore.SecretKind.allCases.map { ($0, $0.title) })
            HStack(spacing: 10) {
                Group {
                    if revealSecret {
                        TextField(model.secretKind == .phrase ? "Secret phrase" : "4–6 digit code", text: $model.secret)
                    } else {
                        SecureField(model.secretKind == .phrase ? "Secret phrase" : "4–6 digit code", text: $model.secret)
                    }
                }
                .keyboardType(model.secretKind == .code ? .numberPad : .default)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                Button { withAnimation(reduceMotion ? nil : .snappy) { revealSecret.toggle() } } label: {
                    Image(systemName: revealSecret ? "eye.slash" : "eye")
                        .contentTransition(.symbolEffect(.replace))
                        .foregroundStyle(.secondary)
                        .frame(width: 32, height: 32).frame(minWidth: 44, minHeight: 44).contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(revealSecret ? "Hide secret" : "Show secret")
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 44)
            .modulaGlass(in: RoundedRectangle(cornerRadius: 14, style: .continuous), interactive: true)
            let hint = ModulaNumberSecretStrength.evaluate(model.secret, kind: model.secretKind)
            HStack(spacing: 8) {
                ForEach(0..<3, id: \.self) { i in
                    Capsule().fill(i < hint.level ? Color.primary : Color.primary.opacity(0.15))
                        .frame(height: 4)
                }
            }
            .animation(reduceMotion ? nil : .snappy, value: hint.level)
            Text(hint.text).font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .contentTransition(.opacity)
        }
        .padding(16)
    }

    private var allowSection: some View {
        ModulaNumberCard(header: "By number, allow", footer: "Messages from people who only have your number wait in Requests until you accept.") {
            toggleRow("Chats", isOn: Binding(get: { store.allowChat }, set: { store.allowChat = $0 }))
            ModulaNumberDivider()
            toggleRow("Voice calls", isOn: Binding(get: { store.allowVoice }, set: { store.allowVoice = $0 }))
            ModulaNumberDivider()
            toggleRow("Video calls", isOn: Binding(get: { store.allowVideo }, set: { store.allowVideo = $0 }))
            ModulaNumberDivider()
            toggleRow("New people go to Requests", isOn: Binding(get: { store.numberOnlyToRequests }, set: { store.numberOnlyToRequests = $0 }))
        }
    }

    private var temporarySection: some View {
        VStack(alignment: .leading, spacing: 10) {
            ModulaSectionHeader(title: "Temporary numbers", style: .caption).padding(.leading, 16)
            ForEach(store.temporaries) { temp in
                ModulaTemporaryNumberCard(temp: temp, canCopy: canExport) {
                    guard canExport else { return }
                    UIPasteboard.general.string = temp.number
                    app.navigation.flash("Temporary number copied", symbol: "doc.on.doc")
                } onDelete: {
                    animate { store.removeTemporary(temp.id) }
                }
                .transition(.asymmetric(insertion: .scale(scale: 0.92).combined(with: .opacity), removal: .opacity))
            }
            Menu {
                Button("Expires in 24 hours", systemImage: "clock") { addTemp("24 hours", 86_400, nil) }
                Button("Expires in 7 days", systemImage: "calendar") { addTemp("7 days", 7 * 86_400, nil) }
                Button("Works once", systemImage: "1.circle") { addTemp("One use", nil, 1) }
                Button("Works 5 times", systemImage: "5.circle") { addTemp("5 uses", nil, 5) }
            } label: {
                Label("New temporary number", systemImage: "plus")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, minHeight: 48)
                    .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .modulaGlass(in: RoundedRectangle(cornerRadius: 18, style: .continuous), interactive: true)
            if store.temporaries.contains(where: { !$0.isActive }) {
                Button("Clear expired") { animate { store.clearExpired() } }
                    .font(.footnote.weight(.semibold)).foregroundStyle(.primary)
                    .padding(.leading, 16)
            }
            ModulaNumberSectionFooter(text: "For strangers, sellers or one-off meetups. They stop working on their own, and your main number stays private.")
        }
    }

    private func addTemp(_ label: String, _ expires: TimeInterval?, _ uses: Int?) {
        HapticEngine.shared.play(.selection)
        animate { store.addTemporary(label: label, expires: expires, uses: uses) }
    }

    private var safetySection: some View {
        ModulaNumberCard(footer: "One tap if your number gets passed around.") {
            Button { confirmBlockRefresh = true } label: {
                HStack(spacing: 12) {
                    Image(systemName: "hand.raised").frame(width: 24)
                    Text("Block & get a new number")
                    Spacer(minLength: 0)
                }
                .foregroundStyle(.primary)
                .padding(.horizontal, 16)
                .frame(minHeight: 50)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private var activitySection: some View {
        ModulaNumberCard(header: "Reached you by number") {
            if store.visits.isEmpty {
                Text(isPreview ? "Shows here once modula Numbers are live." : "No one has used your number yet.")
                    .font(.footnote).foregroundStyle(.secondary)
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ForEach(Array(store.visits.enumerated()), id: \.element.id) { index, visit in
                    if index > 0 { ModulaNumberDivider() }
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(visit.name).fixedSize(horizontal: false, vertical: true)
                            Text("@\(visit.handle) · \(visit.kind)").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        Text(visit.date.formatted(.relative(presentation: .named))).font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 16)
                    .frame(minHeight: 54)
                }
            }
        }
    }

    private var qrSheet: some View {
        NavigationStack {
            VStack(spacing: 18) {
                if !canExport {
                    ContentUnavailableView("Preview number", systemImage: "qrcode",
                                           description: Text("This number was generated on this iPhone and reaches nobody yet, so there is no code to share."))
                } else if let matrix = ModulaQRMatrix.make(store.shareLink.absoluteString) {
                    ModulaBrandedQRCode(matrix: matrix, style: .mono, accent: .black) {
                        Image(systemName: "circle.grid.3x3.fill").font(.title2.weight(.bold)).foregroundStyle(.black)
                    }
                    .frame(width: 220, height: 220)
                    .padding(20)
                    .background(RoundedRectangle(cornerRadius: 28, style: .continuous).fill(.white))
                    .transition(.scale.combined(with: .opacity))
                }
                if canExport {
                    Text(ModulaNumberStore.grouped(store.number)).font(.system(.title, design: .monospaced).weight(.semibold))
                }
            }
            .padding(.top, 20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button { showsQR = false } label: {
                        Text("Done").font(.body.weight(.semibold)).foregroundStyle(.primary)
                            .padding(.horizontal, 14).frame(minHeight: 34)
                            .modulaGlass(in: Capsule(), interactive: true)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

// MARK: Modula Number building blocks

/// Inset grouped glass card with an optional header/footer aligned to the card's 16pt content inset.
struct ModulaNumberCard<Content: View>: View {
    var header: String? = nil
    var footer: String? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let header { ModulaSectionHeader(title: header, style: .caption).padding(.leading, 16) }
            VStack(spacing: 0) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .modulaGlass(in: RoundedRectangle(cornerRadius: 22, style: .continuous), interactive: false)
                .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            if let footer { ModulaNumberSectionFooter(text: footer) }
        }
    }
}

struct ModulaNumberSectionFooter: View {
    let text: String
    var body: some View {
        Text(text).font(.caption).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16)
    }
}

struct ModulaNumberDivider: View {
    var body: some View { Divider().padding(.leading, 16) }
}

/// Monospaced grouped digits that roll like an odometer (staggered per digit) when the number
/// changes, count in from zeros on appear, and blur to dots when hidden. Reduce Motion: cross-fade.
struct ModulaNumberDigits: View {
    let number: String
    let hidden: Bool
    var dimmed = false
    var glow = false
    var size: CGFloat = 46
    /// Roll from this number on appear (the Refresh sheet: old → new). nil = from zeros.
    var startFrom: String? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown: String?

    var body: some View {
        let chars = Array(ModulaNumberStore.grouped(shown ?? number))
        HStack(spacing: 0) {
            ForEach(Array(chars.enumerated()), id: \.offset) { index, char in
                if char == " " {
                    Text(" ")
                } else {
                    Text(hidden ? "•" : String(char))
                        .contentTransition(reduceMotion || hidden ? .opacity : .numericText(value: Double(char.wholeNumberValue ?? 0)))
                        .animation(reduceMotion ? .easeInOut(duration: 0.2)
                                   : .spring(response: 0.55, dampingFraction: 0.78).delay(Double(index) * 0.045), value: shown)
                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: hidden)
                }
            }
        }
        .font(.system(size: size, weight: .semibold, design: .monospaced))
        .foregroundStyle(dimmed ? Color.secondary : Color.primary)
        .blur(radius: hidden && !reduceMotion ? 0.6 : 0)
        .shadow(color: Color.primary.opacity(glow ? 0.55 : 0), radius: glow ? 18 : 0)
        .minimumScaleFactor(0.6)
        .lineLimit(1)
        .onAppear {
            guard shown == nil else { return }
            if reduceMotion { shown = number; return }
            shown = startFrom ?? String(repeating: "0", count: number.count)
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(120))
                shown = number
            }
        }
        .onChange(of: number) { _, value in shown = value }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(hidden ? "Number hidden" : "modula Number " + number.map(String.init).joined(separator: " "))
    }
}

enum ModulaNumberSecretStrength {
    struct Hint { let level: Int; let text: String }

    static func evaluate(_ value: String, kind: ModulaNumberStore.SecretKind) -> Hint {
        switch kind {
        case .code:
            guard !value.isEmpty else { return Hint(level: 0, text: "Use 4 to 6 digits.") }
            guard value.allSatisfy(\.isNumber), (4...6).contains(value.count) else { return Hint(level: 1, text: "Use 4 to 6 digits.") }
            let digits = value.compactMap(\.wholeNumberValue)
            let same = Set(digits).count == 1
            let steps = zip(digits, digits.dropFirst()).map { $1 - $0 }
            let sequential = Set(steps).count == 1 && (steps.first == 1 || steps.first == -1)
            if same || sequential { return Hint(level: 1, text: "Easy to guess. Avoid repeats and runs like 1234.") }
            return Hint(level: value.count >= 6 ? 3 : 2, text: value.count >= 6 ? "Strong code." : "Good. Six digits is stronger.")
        case .phrase:
            let trimmed = value.trimmingCharacters(in: .whitespaces)
            guard trimmed.count >= 3 else { return Hint(level: trimmed.isEmpty ? 0 : 1, text: "Use at least 3 characters.") }
            let words = trimmed.split(separator: " ").count
            if trimmed.count >= 12 || words >= 3 { return Hint(level: 3, text: "Strong phrase.") }
            if trimmed.count >= 7 { return Hint(level: 2, text: "Good. A few words make it stronger.") }
            return Hint(level: 1, text: "Short phrases are easy to guess.")
        }
    }
}

/// Temporary number as a glass card with a countdown ring (time or uses left).
struct ModulaTemporaryNumberCard: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let temp: ModulaNumberStore.Temporary
    var canCopy = true
    let onCopy: () -> Void
    let onDelete: () -> Void
    @State private var copied = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let left = temp.remaining(at: context.date)
            HStack(spacing: 14) {
                ZStack {
                    Circle().stroke(Color.primary.opacity(0.12), lineWidth: 4)
                    Circle().trim(from: 0, to: left)
                        .stroke(Color.primary, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(reduceMotion ? nil : .easeInOut(duration: 0.6), value: left)
                    Image(systemName: temp.expires != nil ? "clock" : "number")
                        .font(.caption.weight(.semibold))
                }
                .frame(width: 38, height: 38)
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(ModulaNumberStore.grouped(temp.number))
                        .font(.body.monospacedDigit().weight(.semibold))
                        .foregroundStyle(temp.isActive ? Color.primary : Color.secondary)
                    Text("\(temp.label) · \(temp.status)").font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if temp.isActive, canCopy {
                    Button {
                        onCopy()
                        withAnimation(reduceMotion ? nil : .snappy) { copied = true }
                        Task { @MainActor in
                            try? await Task.sleep(for: .seconds(1.4))
                            withAnimation(reduceMotion ? nil : .snappy) { copied = false }
                        }
                    } label: {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            .contentTransition(.symbolEffect(.replace))
                            .font(.footnote.weight(.semibold)).foregroundStyle(.primary)
                            .frame(width: 34, height: 34).frame(minWidth: 44, minHeight: 44).contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .modulaGlass(in: Circle(), interactive: true)
                    .accessibilityLabel("Copy temporary number")
                }
                Menu {
                    Button("Delete", systemImage: "trash", role: .destructive, action: onDelete)
                } label: {
                    Image(systemName: "ellipsis").font(.footnote.weight(.semibold)).foregroundStyle(.primary)
                        .frame(width: 34, height: 34)
                }
                .modulaGlass(in: Circle(), interactive: true)
                .accessibilityLabel("More for this number")
            }
            .padding(14)
            .modulaGlass(in: RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: false)
            .opacity(temp.isActive ? 1 : 0.6)
        }
    }
}

/// Glass confirmation for Refresh: old number → new one rolling in. Shuffle for another.
struct ModulaNumberRefreshSheet: View {
    let old: String
    let onConfirm: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var candidate = ModulaNumberStore.generate()

    var body: some View {
        VStack(spacing: 18) {
            Text("Get a new number?").font(.title3.bold())
            VStack(spacing: 6) {
                Text("Current").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Text(ModulaNumberStore.grouped(old))
                    .font(.system(size: 22, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .strikethrough(true, color: .secondary)
                Image(systemName: "arrow.down").font(.footnote.weight(.bold)).foregroundStyle(.secondary).padding(.vertical, 2)
                Text("New").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                ModulaNumberDigits(number: candidate, hidden: false, size: 40, startFrom: old)
            }
            .padding(.vertical, 18)
            .frame(maxWidth: .infinity)
            .modulaGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous), interactive: false)
            Text("Your old number stops working straight away. Temporary numbers keep working.")
                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button { onConfirm(candidate) } label: {
                Text("Use New Number").frame(maxWidth: .infinity)
            }
            .buttonStyle(.modulaPrimary)
            HStack(spacing: 10) {
                glass("Shuffle", "shuffle") {
                    HapticEngine.shared.play(.selection)
                    candidate = ModulaNumberStore.generate()
                }
                glass("Cancel", "xmark") { dismiss() }
            }
        }
        .padding(20)
        .accessibilityIdentifier("modulaNumber.refresh")
    }

    private func glass(_ title: String, _ symbol: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Label(title, systemImage: symbol)
                .font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                .frame(maxWidth: .infinity, minHeight: 48)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .modulaGlass(in: Capsule(), interactive: true)
    }
}


// MARK: - Call notes (local, t235u)

@MainActor @Observable
final class CallNotesStore {
    static let shared = CallNotesStore()
    private static let key = "calls.notes.v1"
    private var notes: [String: String]

    private init() {
        notes = UserDefaults.standard.dictionary(forKey: Self.key) as? [String: String] ?? [:]
    }

    func note(for callID: String) -> String? {
        guard let text = notes[callID], !text.isEmpty else { return nil }
        return text
    }

    func set(_ text: String, for callID: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        notes[callID] = trimmed.isEmpty ? nil : String(trimmed.prefix(500))
        UserDefaults.standard.set(notes, forKey: Self.key)
    }
}
