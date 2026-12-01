import AVFoundation
import Foundation
import Observation
@preconcurrency import WebRTC

enum CallMediaConnection: Sendable, Equatable {
    case new, checking, connected, disconnected, failed, closed
}

/// Live link quality from WebRTC stats (round-trip time on the active candidate pair and audio packet loss).
enum CallLinkQuality: Int, Sendable, Equatable, Comparable {
    case poor = 1, fair, good

    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    var label: String {
        switch self {
        case .good: "Good connection"
        case .fair: "Fair connection"
        case .poor: "Weak connection"
        }
    }

    /// 0…1 fill for the `cellularbars` symbol.
    var bars: Double { Double(rawValue) / 3 }

    /// RTT under 250 ms with <3 % loss is good, under 500 ms / <8 % fair, otherwise poor. nil = no data yet.
    static func from(rttMs: Double?, lossFraction: Double?) -> CallLinkQuality? {
        guard rttMs != nil || lossFraction != nil else { return nil }
        let rtt = rttMs ?? 0, loss = lossFraction ?? 0
        if rtt < 250 && loss < 0.03 { return .good }
        if rtt < 500 && loss < 0.08 { return .fair }
        return .poor
    }
}

/// WebRTC peer connection for one 1:1 call: Opus audio, optional camera video, trickle ICE,
/// ICE restart for network changes. Media is DTLS-SRTP between the two phones (or via TURN,
/// which relays encrypted packets it cannot read). This is transport encryption, not a
/// verified end-to-end identity, and the UI never claims otherwise.
@MainActor @Observable
final class CallMediaEngine {
    private(set) var connection: CallMediaConnection = .new
    private(set) var localVideoTrack: RTCVideoTrack?
    private(set) var remoteVideoTrack: RTCVideoTrack?
    private(set) var isMuted = false
    private(set) var isCameraOn = false
    private(set) var isFrontCamera = true
    private(set) var isSpeakerOn = false
    /// Voice-only mode for a video call: camera off and the next renegotiation
    /// offers no video, so the far end stops sending video too.
    private(set) var isVoiceOnly = false
    /// Sampled every 3 s while connected; nil before the first sample or when stats aren't available.
    private(set) var linkQuality: CallLinkQuality?
    @ObservationIgnored private var qualityTask: Task<Void, Never>?
    /// Cumulative audio counters from the previous sample, so loss is measured per interval.
    @ObservationIgnored private var lastAudioCounters: (lost: Double, received: Double)?
    /// Whether the far end can hear DTMF tones right now (audio sender up and negotiated).
    var canSendDTMF: Bool { audioSender?.dtmfSender?.canInsertDtmf ?? false }

    /// Local ICE candidates to send over signalling.
    @ObservationIgnored var onLocalCandidate: ((CallIceCandidate) -> Void)?
    @ObservationIgnored var onConnectionChange: ((CallMediaConnection) -> Void)?

    @ObservationIgnored private var peer: RTCPeerConnection?
    @ObservationIgnored private var observer: PeerObserver?
    @ObservationIgnored private var audioTrack: RTCAudioTrack?
    @ObservationIgnored private var audioSender: RTCRtpSender?
    @ObservationIgnored private var videoSource: RTCVideoSource?
    @ObservationIgnored private var capturer: RTCCameraVideoCapturer?
    @ObservationIgnored private var pendingRemoteCandidates: [CallIceCandidate] = []
    @ObservationIgnored private var hasRemoteDescription = false
    @ObservationIgnored let mediaKind: CallMediaKind

    private static let factory: RTCPeerConnectionFactory = {
        _ = RTCInitializeSSL()
        return RTCPeerConnectionFactory(
            encoderFactory: RTCDefaultVideoEncoderFactory(),
            decoderFactory: RTCDefaultVideoDecoderFactory()
        )
    }()

    init(mediaKind: CallMediaKind) {
        self.mediaKind = mediaKind
        isSpeakerOn = mediaKind == .video
    }

    /// CallKit owns audio-session activation; WebRTC must wait for `didActivate`.
    static func prepareAudioSessionForCallKit() {
        let session = RTCAudioSession.sharedInstance()
        session.useManualAudio = true
        session.isAudioEnabled = false
    }

    static func configureAudioSession(for kind: CallMediaKind) {
        let session = RTCAudioSession.sharedInstance()
        let configuration = RTCAudioSessionConfiguration.webRTC()
        configuration.category = AVAudioSession.Category.playAndRecord.rawValue
        configuration.mode = kind == .video ? AVAudioSession.Mode.videoChat.rawValue : AVAudioSession.Mode.voiceChat.rawValue
        session.lockForConfiguration()
        defer { session.unlockForConfiguration() }
        try? session.setConfiguration(configuration)
    }

    static func audioSessionActivated(_ audioSession: AVAudioSession) {
        let session = RTCAudioSession.sharedInstance()
        session.audioSessionDidActivate(audioSession)
        session.isAudioEnabled = true
    }

    static func audioSessionDeactivated(_ audioSession: AVAudioSession) {
        let session = RTCAudioSession.sharedInstance()
        session.audioSessionDidDeactivate(audioSession)
        session.isAudioEnabled = false
    }

    // MARK: Lifecycle

    func start(ice: CallIceConfig) -> Bool {
        guard peer == nil else { return true }
        let configuration = RTCConfiguration()
        configuration.iceServers = ice.servers.map { RTCIceServer(urlStrings: $0.urls, username: $0.username, credential: $0.credential) }
        configuration.iceTransportPolicy = ice.relayOnly ? .relay : .all
        configuration.sdpSemantics = .unifiedPlan
        configuration.bundlePolicy = .maxBundle
        configuration.rtcpMuxPolicy = .require
        configuration.continualGatheringPolicy = .gatherContinually
        let constraints = RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: ["DtlsSrtpKeyAgreement": kRTCMediaConstraintsValueTrue])
        let observer = PeerObserver { [weak self] event in
            Task { @MainActor in self?.handle(event) }
        }
        let made: RTCPeerConnection? = Self.factory.peerConnection(with: configuration, constraints: constraints, delegate: observer)
        guard let peer = made else { return false }
        self.observer = observer
        self.peer = peer

        let audioSource = Self.factory.audioSource(with: RTCMediaConstraints(mandatoryConstraints: nil, optionalConstraints: nil))
        let audio = Self.factory.audioTrack(with: audioSource, trackId: "modula-audio")
        audio.isEnabled = !isMuted
        audioSender = peer.add(audio, streamIds: ["modula"])
        audioTrack = audio

        if mediaKind == .video {
            let source = Self.factory.videoSource()
            let track = Self.factory.videoTrack(with: source, trackId: "modula-video")
            _ = peer.add(track, streamIds: ["modula"])
            videoSource = source
            capturer = RTCCameraVideoCapturer(delegate: source)
            localVideoTrack = track
            setCamera(on: true)
        }
        applySpeaker()
        return true
    }

    func close() {
        qualityTask?.cancel()
        qualityTask = nil
        linkQuality = nil
        lastAudioCounters = nil
        capturer?.stopCapture()
        capturer = nil
        localVideoTrack = nil
        remoteVideoTrack = nil
        videoSource = nil
        audioTrack = nil
        audioSender = nil
        isVoiceOnly = false
        peer?.close()
        peer = nil
        observer = nil
        pendingRemoteCandidates = []
        hasRemoteDescription = false
        connection = .closed
    }

    // MARK: Negotiation

    func makeOffer(iceRestart: Bool = false) async throws -> String {
        guard let peer else { throw APIError.invalidResponse }
        if iceRestart { peer.restartIce() }
        let constraints = offerConstraints
        // Completions run on WebRTC's signalling thread. They are @Sendable so they never
        // inherit (and dynamically assert) main-actor isolation; only the SDP string crosses.
        let sdp: String = try await withCheckedThrowingContinuation { continuation in
            peer.offer(for: constraints, completionHandler: { @Sendable description, error in
                if let sdp = description?.sdp { continuation.resume(returning: sdp) }
                else { continuation.resume(throwing: error ?? APIError.invalidResponse) }
            })
        }
        try await setLocal(RTCSessionDescription(type: .offer, sdp: sdp))
        return sdp
    }

    func acceptOffer(_ sdp: String) async throws -> String {
        guard let peer else { throw APIError.invalidResponse }
        try await setRemote(RTCSessionDescription(type: .offer, sdp: sdp))
        let constraints = offerConstraints
        let answer: String = try await withCheckedThrowingContinuation { continuation in
            peer.answer(for: constraints, completionHandler: { @Sendable description, error in
                if let sdp = description?.sdp { continuation.resume(returning: sdp) }
                else { continuation.resume(throwing: error ?? APIError.invalidResponse) }
            })
        }
        try await setLocal(RTCSessionDescription(type: .answer, sdp: answer))
        return answer
    }

    func acceptAnswer(_ sdp: String) async throws {
        try await setRemote(RTCSessionDescription(type: .answer, sdp: sdp))
    }

    func addRemoteCandidate(_ candidate: CallIceCandidate) {
        guard hasRemoteDescription, let peer else {
            if pendingRemoteCandidates.count < 256 { pendingRemoteCandidates.append(candidate) }
            return
        }
        let ice = RTCIceCandidate(sdp: candidate.sdp, sdpMLineIndex: candidate.sdpMLineIndex, sdpMid: candidate.sdpMid)
        peer.add(ice, completionHandler: { @Sendable _ in })
    }

    /// Current local description, including every candidate gathered so far. Re-sent when the
    /// first offer reached the server before the other phone's socket was connected.
    var localSDP: String? { peer?.localDescription?.sdp }

    /// A new negotiation (ICE restart) starts with a fresh candidate queue.
    func beginRenegotiation() {
        hasRemoteDescription = false
        pendingRemoteCandidates = []
    }

    private var offerConstraints: RTCMediaConstraints {
        RTCMediaConstraints(mandatoryConstraints: [
            kRTCMediaConstraintsOfferToReceiveAudio: kRTCMediaConstraintsValueTrue,
            kRTCMediaConstraintsOfferToReceiveVideo: (mediaKind == .video && !isVoiceOnly) ? kRTCMediaConstraintsValueTrue : kRTCMediaConstraintsValueFalse,
        ], optionalConstraints: nil)
    }

    private func setLocal(_ description: RTCSessionDescription) async throws {
        guard let peer else { throw APIError.invalidResponse }
        let _: Void = try await withCheckedThrowingContinuation { continuation in
            peer.setLocalDescription(description, completionHandler: { @Sendable error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            })
        }
    }

    private func setRemote(_ description: RTCSessionDescription) async throws {
        guard let peer else { throw APIError.invalidResponse }
        let _: Void = try await withCheckedThrowingContinuation { continuation in
            peer.setRemoteDescription(description, completionHandler: { @Sendable error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            })
        }
        hasRemoteDescription = true
        let queued = pendingRemoteCandidates
        pendingRemoteCandidates = []
        for candidate in queued { addRemoteCandidate(candidate) }
    }

    // MARK: Controls

    func setMuted(_ muted: Bool) {
        isMuted = muted
        audioTrack?.isEnabled = !muted
    }

    func setCamera(on: Bool) {
        guard mediaKind == .video, let capturer else { return }
        isCameraOn = on
        localVideoTrack?.isEnabled = on
        if on { startCapture(capturer) } else { capturer.stopCapture() }
    }

    func flipCamera() {
        guard mediaKind == .video, let capturer, isCameraOn else { return }
        isFrontCamera.toggle()
        startCapture(capturer)
    }

    func setSpeaker(_ on: Bool) {
        isSpeakerOn = on
        applySpeaker()
    }

    /// Sends DTMF tones to the far end over the WebRTC audio sender (in-band, so the
    /// far end hears them like a normal phone keypad — IVR menus, conference codes).
    /// Returns false when the audio sender is not ready yet; the UI disables the
    /// keypad in that case instead of playing a tone that goes nowhere.
    func sendDTMF(_ tones: String) -> Bool {
        guard let dtmf = audioSender?.dtmfSender, dtmf.canInsertDtmf else { return false }
        return dtmf.insertDtmf(tones, duration: 0.1, interToneGap: 0.07)
    }

    /// Voice-only mode for a video call: camera off, and the next renegotiation
    /// offers no video (see `offerConstraints`), so the far end stops sending
    /// video too. Switching back re-offers video. The UI gates on this flag so a
    /// stale remote track never shows as a black video area.
    func setVoiceOnly(_ on: Bool) {
        guard mediaKind == .video else { return }
        isVoiceOnly = on
        if on { setCamera(on: false) } else { setCamera(on: true) }
    }

    /// Current audio output, for the in-call Audio panel (e.g. "Speaker", "AirPods").
    static func currentAudioRouteName() -> String {
        AVAudioSession.sharedInstance().currentRoute.outputs.first?.portName ?? "Phone"
    }

    private func applySpeaker() {
        let session = RTCAudioSession.sharedInstance()
        session.lockForConfiguration()
        defer { session.unlockForConfiguration() }
        try? session.overrideOutputAudioPort(isSpeakerOn ? .speaker : .none)
    }

    private func startCapture(_ capturer: RTCCameraVideoCapturer) {
        let position: AVCaptureDevice.Position = isFrontCamera ? .front : .back
        guard let device = RTCCameraVideoCapturer.captureDevices().first(where: { $0.position == position })
                ?? RTCCameraVideoCapturer.captureDevices().first else { return }
        // ~720p keeps a 1:1 call sharp without burning battery or uplink.
        let formats = RTCCameraVideoCapturer.supportedFormats(for: device)
        let format = formats.min { lhs, rhs in
            let l = CMVideoFormatDescriptionGetDimensions(lhs.formatDescription)
            let r = CMVideoFormatDescriptionGetDimensions(rhs.formatDescription)
            return abs(Int(l.width) * Int(l.height) - 1280 * 720) < abs(Int(r.width) * Int(r.height) - 1280 * 720)
        }
        guard let format else { return }
        let maxRate = format.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 30
        capturer.startCapture(with: device, format: format, fps: Int(min(30, maxRate)))
    }

    // MARK: Peer events

    private func handle(_ event: PeerObserver.Event) {
        switch event {
        case .candidate(let candidate):
            onLocalCandidate?(candidate)
        case .connection(let state):
            guard state != connection else { return }
            connection = state
            onConnectionChange?(state)
            if state == .connected { startQualitySampling() }
        case .tracksChanged:
            refreshRemoteVideo()
        }
    }

    // MARK: Link quality

    private func startQualitySampling() {
        guard qualityTask == nil else { return }
        qualityTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled, let self else { return }
                self.sampleQuality()
            }
        }
    }

    private func sampleQuality() {
        guard let peer, connection == .connected else { return }
        Self.requestStats(peer) { [weak self] sample in
            Task { @MainActor in self?.apply(sample) }
        }
    }

    private func apply(_ sample: CallStatsSample) {
        var loss: Double?
        if let lost = sample.audioLost, let received = sample.audioReceived {
            if let last = lastAudioCounters {
                let dLost = max(0, lost - last.lost), dReceived = max(0, received - last.received)
                if dLost + dReceived > 0 { loss = dLost / (dLost + dReceived) }
            }
            lastAudioCounters = (lost, received)
        }
        let next = CallLinkQuality.from(rttMs: sample.rttMs, lossFraction: loss)
        if let next, next != linkQuality { linkQuality = next }
    }

    /// Built outside the main actor on purpose: WebRTC calls the handler on its own thread.
    nonisolated private static func requestStats(_ peer: RTCPeerConnection, completion: @escaping @Sendable (CallStatsSample) -> Void) {
        peer.statistics { report in
            completion(CallStatsSample(report.statistics.values.map { (type: $0.type, values: $0.values) }))
        }
    }

    private func refreshRemoteVideo() {
        guard let peer else { remoteVideoTrack = nil; return }
        let track = peer.transceivers
            .first { $0.mediaType == .video }
            .flatMap { $0.receiver.track as? RTCVideoTrack }
        if track !== remoteVideoTrack { remoteVideoTrack = track }
    }
}

/// Sendable numbers pulled out of an RTCStatisticsReport on WebRTC's thread.
struct CallStatsSample: Sendable, Equatable {
    var rttMs: Double?
    var audioLost: Double?
    var audioReceived: Double?

    init(rttMs: Double? = nil, audioLost: Double? = nil, audioReceived: Double? = nil) {
        self.rttMs = rttMs
        self.audioLost = audioLost
        self.audioReceived = audioReceived
    }

    /// `entries` are (stat type, values). Uses the nominated, succeeded candidate pair's current RTT and the
    /// audio inbound-rtp packet counters.
    init(_ entries: [(type: String, values: [String: NSObject])]) {
        for entry in entries {
            switch entry.type {
            case "candidate-pair":
                let v = entry.values
                guard (v["state"] as? String) == "succeeded", (v["nominated"] as? NSNumber)?.boolValue ?? true,
                      let rtt = v["currentRoundTripTime"] as? NSNumber else { continue }
                rttMs = rtt.doubleValue * 1000
            case "inbound-rtp":
                let v = entry.values
                guard ((v["kind"] ?? v["mediaType"]) as? String) == "audio" else { continue }
                audioLost = (v["packetsLost"] as? NSNumber)?.doubleValue
                audioReceived = (v["packetsReceived"] as? NSNumber)?.doubleValue
            default:
                continue
            }
        }
    }
}

/// WebRTC calls its delegate on the signalling thread. Only Sendable values leave this object;
/// the engine hops to the main actor before touching state.
private final class PeerObserver: NSObject, RTCPeerConnectionDelegate, @unchecked Sendable {
    enum Event: Sendable {
        case candidate(CallIceCandidate)
        case connection(CallMediaConnection)
        case tracksChanged
    }

    private let emit: @Sendable (Event) -> Void

    init(emit: @escaping @Sendable (Event) -> Void) {
        self.emit = emit
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange stateChanged: RTCSignalingState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd stream: RTCMediaStream) { emit(.tracksChanged) }
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove stream: RTCMediaStream) { emit(.tracksChanged) }
    func peerConnectionShouldNegotiate(_ peerConnection: RTCPeerConnection) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceGatheringState) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didRemove candidates: [RTCIceCandidate]) {}
    func peerConnection(_ peerConnection: RTCPeerConnection, didOpen dataChannel: RTCDataChannel) {}

    func peerConnection(_ peerConnection: RTCPeerConnection, didGenerate candidate: RTCIceCandidate) {
        emit(.candidate(CallIceCandidate(sdp: candidate.sdp, sdpMid: candidate.sdpMid, sdpMLineIndex: candidate.sdpMLineIndex)))
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didChange newState: RTCIceConnectionState) {
        let mapped: CallMediaConnection
        switch newState {
        case .new: mapped = .new
        case .checking: mapped = .checking
        case .connected, .completed: mapped = .connected
        case .disconnected: mapped = .disconnected
        case .failed: mapped = .failed
        case .closed: mapped = .closed
        default: return
        }
        emit(.connection(mapped))
    }

    func peerConnection(_ peerConnection: RTCPeerConnection, didAdd rtpReceiver: RTCRtpReceiver, streams mediaStreams: [RTCMediaStream]) {
        emit(.tracksChanged)
    }
}
