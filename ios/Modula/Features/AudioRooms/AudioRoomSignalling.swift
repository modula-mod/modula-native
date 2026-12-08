import AVFoundation
import Foundation

// MARK: - Room signalling socket (protocol v1, shared calls hub)
//
// The server speaks the shared calls signalling hub, room-scoped:
// it sends `server.ready` (payload: `actorId`, `heartbeatMs`,
// `ticketTtlMs`, `room`), `audio-room.snapshot` (payload: `room`),
// `server.ack`, `pong` and `error` (payload: `code`, `messageId`,
// `retryable`). The client sends `client.ready` and `ping` only — frames
// carry `protocolVersion` 1, a `messageId` and the room id as `callId`
// (same envelope as `CallSignalling.frame`).
//
// There are NO `room.mute` / `room.hand_raise` / `room.reaction` frames: the
// hub only relays SDP/ICE between speaking peers and the server rejects any
// other client type, so mute, hand-raise and reactions all go over REST.
// This client also sends no SDP/ICE: there is no WebRTC engine in this
// build (models C9), so it never claims to be a speaking peer.
//
// Losing the socket never ends the room by itself: the store keeps polling
// the room over REST, so the UI stays correct if the socket is not live yet.

/// Protocol v1 for audio-room sockets, mirroring `CallSignalling`.
enum AudioRoomSignalling {
    static let protocolVersion = CallSignalling.protocolVersion

    static func isSignallingPath(_ path: String) -> Bool {
        path.range(of: "^/v1/audio-rooms/[0-9a-f-]{36}/signalling$", options: .regularExpression) != nil
    }
}

@MainActor
final class AudioRoomSignallingClient {
    enum Event: Sendable {
        /// Full room DTO in `payload.room`.
        case snapshot(JSONValue)
        /// `server.ready`: my actor id, the heartbeat interval, and the
        /// room snapshot the server sent with it.
        case ready(actorID: String, heartbeatMs: Int, room: JSONValue?)
        case error(String)
        case closed(Int)
    }

    var onEvent: ((Event) -> Void)?
    private(set) var isOpen = false
    private var roomID: AudioRoomID?
    private var task: URLSessionWebSocketTask?
    private var session: URLSession?
    private var pump: Task<Void, Never>?
    private var heart: Task<Void, Never>?

    func connect(_ request: URLRequest, roomID: AudioRoomID) {
        close()
        self.roomID = roomID
        let session = URLSession(configuration: .ephemeral)
        let socket = session.webSocketTask(with: request)
        socket.maximumMessageSize = 128 * 1024
        self.session = session
        task = socket
        socket.resume()
        pump = Task { [weak self] in await self?.listen(socket) }
    }

    func close() {
        pump?.cancel(); pump = nil
        heart?.cancel(); heart = nil
        task?.cancel(with: .normalClosure, reason: nil); task = nil
        session?.invalidateAndCancel(); session = nil
        isOpen = false
        roomID = nil
    }

    // MARK: Outgoing frames

    /// Sent when the server says it is ready; the server answers with an
    /// `audio-room.snapshot`.
    private func sendClientReady() {
        send("client.ready", payload: [:])
    }

    private func sendPing() {
        send("ping", payload: [:])
    }

    private func send(_ type: String, payload: [String: JSONValue]) {
        guard let task, let roomID,
              let text = CallSignalling.frame(type: type, callID: roomID, negotiationID: nil, payload: payload)
        else { return }
        task.send(.string(text)) { @Sendable _ in }
    }

    // MARK: Incoming frames

    private func listen(_ socket: URLSessionWebSocketTask) async {
        while !Task.isCancelled, task === socket {
            do {
                let message = try await socket.receive()
                let data: Data
                switch message {
                case .string(let text): data = Data(text.utf8)
                case .data(let value): data = value
                @unknown default: continue
                }
                handle(data)
            } catch {
                break
            }
        }
        guard task === socket else { return }
        let code = socket.closeCode.rawValue
        isOpen = false
        heart?.cancel(); heart = nil
        task = nil
        // The socket is dead: invalidate its session here, not only in close().
        // Otherwise a client discarded without close() orphans an
        // un-invalidated URLSession — one leaked session per dropped room
        // socket, the same shape as the messaging-socket leak.
        session?.invalidateAndCancel(); session = nil
        onEvent?(.closed(code))
    }

    private func handle(_ data: Data) {
        guard let value = try? JSONDecoder().decode(JSONValue.self, from: data),
              let type = value["type"]?.string
        else { return }
        let payload = value["payload"]
        switch type {
        case "server.ready":
            isOpen = true
            let heartbeat = max(5_000, payload?["heartbeatMs"]?.int ?? 15_000)
            startHeartbeat(every: heartbeat)
            onEvent?(.ready(
                actorID: payload?["actorId"]?.string ?? "",
                heartbeatMs: heartbeat,
                room: payload?["room"]
            ))
            sendClientReady()
        case "audio-room.snapshot":
            if let room = payload?["room"] { onEvent?(.snapshot(room)) }
        case "server.ack", "pong":
            break
        case "error":
            onEvent?(.error(payload?["code"]?.string ?? "UNKNOWN"))
        default:
            break
        }
    }

    private func startHeartbeat(every ms: Int) {
        heart?.cancel()
        heart = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(ms))
                guard !Task.isCancelled else { return }
                self?.sendPing()
            }
        }
    }
}

// MARK: - Local audio session for a room
//
// Voice-chat session only (no camera — rooms are audio-only). There is no
// SFU client SDK in this build (models C9): the session makes the mic and
// speaker behave like a call, the server decides the media plane, and
// muting another speaker is enforced server-side via
// `POST .../participants/:actorId/mute`.

enum AudioRoomAudioSession {
    /// Configures the shared session for voice chat and activates it.
    /// Throws if the session cannot be configured (e.g. another app holds it).
    static func activate() throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(
            .playAndRecord,
            mode: .voiceChat,
            options: [.defaultToSpeaker, .allowBluetoothHFP, .allowBluetoothA2DP]
        )
        try session.setActive(true, options: [])
    }

    static func deactivate() {
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
    }

    static func setSpeaker(_ enabled: Bool) throws {
        try AVAudioSession.sharedInstance().overrideOutputAudioPort(enabled ? .speaker : .none)
    }
}
