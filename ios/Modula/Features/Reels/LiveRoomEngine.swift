import Foundation
import LiveKit

/// LiveKit room wrapper for P1 LIVE streaming.
///
/// One room per stream. The host publishes camera + microphone; viewers join
/// as subscribers only (no local tracks). The API owns identity: the app
/// never talks to LiveKit without a server-minted token for that stream and
/// role (DESIGN.md §4).
///
/// The SDK ships its own WebRTC build (`LiveKitWebRTC`, LK-prefixed symbols),
/// deliberately isolated so it coexists with the app's existing `stasel/WebRTC`
/// used by 1:1 calls. Pinned to client-sdk-swift 2.20.1 (exact).
///
/// Audio: LiveKit configures the AVAudioSession on connect (play-and-record
/// for the host, playback for viewers). If a 1:1 call is active when a live
/// starts, the live takes the session; the call UI is responsible for ending
/// first.
///
/// Threading: `RoomDelegate` callbacks arrive on threads LiveKit does not
/// guarantee, so every delegate method is `nonisolated` and hops onto the
/// main actor before touching observed state.
@MainActor @Observable
final class LiveRoomEngine: RoomDelegate {
    enum State: Equatable {
        case idle
        case connecting
        case connected
        case failed(String)
    }

    private(set) var state: State = .idle
    /// The host's own camera track, for the in-room self preview.
    private(set) var localVideoTrack: VideoTrack?
    /// The first remote video track in the room — in v1 that is the host.
    private(set) var remoteVideoTrack: VideoTrack?
    private(set) var isCameraEnabled = false
    private(set) var isMicrophoneEnabled = false
    private(set) var isFrontCamera = true
    private(set) var remoteParticipantCount = 0

    private let room = Room()
    private var publishing = false

    init() {
        room.delegates.add(delegate: self)
    }

    /// Connect with a server-minted token. When `publish` is true (host),
    /// camera + microphone are published after connect; viewers subscribe
    /// only (auto-subscribe is the SDK default).
    func connect(url: String, token: String, publish: Bool) async throws {
        guard state != .connected, state != .connecting else { return }
        publishing = publish
        state = .connecting
        do {
            try await room.connect(url: url, token: token)
            if publish {
                try await setCameraEnabled(true)
                try await setMicrophoneEnabled(true)
            }
            state = .connected
            // Seed presence from the room itself, not only from later
            // join/leave delegates, so people already here are counted.
            remoteParticipantCount = room.remoteParticipants.count
            refreshRemoteVideo()
        } catch {
            state = .failed(error.localizedDescription)
            throw error
        }
    }

    func disconnect() async {
        if publishing {
            try? await setCameraEnabled(false)
            try? await setMicrophoneEnabled(false)
        }
        await room.disconnect()
        localVideoTrack = nil
        remoteVideoTrack = nil
        remoteParticipantCount = 0
        isCameraEnabled = false
        isMicrophoneEnabled = false
        publishing = false
        state = .idle
    }

    func setCameraEnabled(_ enabled: Bool) async throws {
        let publication = try await room.localParticipant.setCamera(enabled: enabled)
        isCameraEnabled = enabled
        if enabled {
            localVideoTrack = publication?.track as? VideoTrack
                ?? room.localParticipant.localVideoTracks.first?.track as? VideoTrack
        } else {
            localVideoTrack = nil
        }
    }

    func setMicrophoneEnabled(_ enabled: Bool) async throws {
        try await room.localParticipant.setMicrophone(enabled: enabled)
        isMicrophoneEnabled = enabled
    }

    /// Front/back flip for the host camera. No-op when the camera is off.
    func flipCamera() async {
        guard isCameraEnabled else { return }
        guard let local = room.localParticipant.localVideoTracks.first?.track as? LocalVideoTrack,
              let capturer = local.capturer as? CameraCapturer else { return }
        if (try? await capturer.switchCameraPosition()) == true {
            isFrontCamera.toggle()
        }
    }

    // MARK: - RoomDelegate (nonisolated: LiveKit calls on any thread)

    nonisolated func room(_ room: Room, didUpdateConnectionState connectionState: ConnectionState, from oldConnectionState: ConnectionState) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            switch connectionState {
            case .connected: state = .connected
            case .connecting, .reconnecting: if state != .connected { state = .connecting }
            case .disconnected: if state == .connected { state = .failed("Connection to the live room was lost.") }
            case .disconnecting: break
            @unknown default: break
            }
        }
    }

    nonisolated func roomDidConnect(_ room: Room) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            state = .connected
            remoteParticipantCount = room.remoteParticipants.count
            refreshRemoteVideo()
        }
    }

    nonisolated func room(_ room: Room, didFailToConnectWithError error: LiveKitError?) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            state = .failed(error?.localizedDescription ?? "Couldn't connect to the live room.")
        }
    }

    nonisolated func room(_ room: Room, didDisconnectWithError error: LiveKitError?) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            if state == .connected {
                state = .failed(error?.localizedDescription ?? "Connection to the live room was lost.")
            }
        }
    }

    nonisolated func room(_ room: Room, participantDidConnect participant: RemoteParticipant) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            remoteParticipantCount = room.remoteParticipants.count
            refreshRemoteVideo()
        }
    }

    nonisolated func room(_ room: Room, participantDidDisconnect participant: RemoteParticipant) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            remoteParticipantCount = room.remoteParticipants.count
            if let video = participant.videoTracks.first?.track as? VideoTrack,
               remoteVideoTrack?.sid == video.sid {
                remoteVideoTrack = nil
            }
            refreshRemoteVideo()
        }
    }

    nonisolated func room(_ room: Room, participant: LocalParticipant, didPublishTrack publication: LocalTrackPublication) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            if localVideoTrack == nil {
                localVideoTrack = publication.track as? VideoTrack
            }
        }
    }

    nonisolated func room(_ room: Room, participant: RemoteParticipant, didSubscribeTrack publication: RemoteTrackPublication) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            if let video = publication.track as? VideoTrack {
                remoteVideoTrack = video
            }
            refreshRemoteVideo()
        }
    }

    nonisolated func room(_ room: Room, participant: RemoteParticipant, didUnsubscribeTrack publication: RemoteTrackPublication) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            if let video = publication.track as? VideoTrack, remoteVideoTrack?.sid == video.sid {
                remoteVideoTrack = nil
            }
            refreshRemoteVideo()
        }
    }

    /// The host is the only publisher in v1, so the first remote video track
    /// in the room is the stream. Re-run on every membership/track event so a
    /// rejoining host reattaches without a manual refresh.
    private func refreshRemoteVideo() {
        guard remoteVideoTrack == nil else { return }
        for participant in room.remoteParticipants.values {
            if let video = participant.videoTracks.first?.track as? VideoTrack {
                remoteVideoTrack = video
                return
            }
        }
    }
}
