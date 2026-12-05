import AVFoundation
import Foundation

// MARK: - Room signalling socket (protocol v1, same frame shape as calls)
//
// Frames are `{"type": ..., "payload": {...}}`. The server sends
// `room.snapshot` (full room DTO), `room.ended`, and `room.error`. The client
// sends `room.mute` (stop/start forwarding my mic), `room.hand_raise`,
// `room.hand_lower` and `room.reaction`. Losing the socket never ends the
// room by itself: the store keeps polling the room over REST (assumption A4).

@MainActor
final class AudioRoomSignallingClient {
    enum Event: Sendable {
        /// Full room DTO in `payload.room`.
        case snapshot(JSONValue)
        case ended
        case error(String)
        case closed(Int)
    }

    var onEvent: ((Event) -> Void)?
    private(set) var isOpen = false
    private var task: URLSessionWebSocketTask?
    private var session: URLSession?
    private var pump: Task<Void, Never>?

    func connect(_ request: URLRequest) {
        close()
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
        task?.cancel(with: .normalClosure, reason: nil); task = nil
        session?.invalidateAndCancel(); session = nil
        isOpen = false
    }

    // MARK: Outgoing frames

    func sendMute(_ muted: Bool) {
        send("room.mute", payload: ["muted": .bool(muted)])
    }

    func sendHandRaise(_ raised: Bool) {
        send(raised ? "room.hand_raise" : "room.hand_lower", payload: [:])
    }

    func sendReaction(_ kind: AudioRoomReactionKind) {
        send("room.reaction", payload: ["kind": .string(kind.rawValue)])
    }

    private func send(_ type: String, payload: [String: JSONValue]) {
        guard let task else { return }
        let frame: JSONValue = .object(["type": .string(type), "payload": .object(payload)])
        guard let data = try? JSONEncoder().encode(frame) else { return }
        task.send(.data(data)) { [weak self] error in
            guard let error else { return }
            Task { @MainActor in self?.onEvent?(.error(error.localizedDescription)) }
        }
    }

    // MARK: Incoming frames

    private func listen(_ socket: URLSessionWebSocketTask) async {
        while !Task.isCancelled {
            do {
                let message = try await socket.receive()
                switch message {
                case .string(let text):
                    handle(Data(text.utf8))
                case .data(let data):
                    handle(data)
                @unknown default:
                    break
                }
            } catch {
                isOpen = false
                onEvent?(.closed((error as? URLError)?.code.rawValue ?? -1))
                return
            }
        }
    }

    private func handle(_ data: Data) {
        guard let value = try? JSONDecoder().decode(JSONValue.self, from: data),
              let type = value["type"]?.string
        else { return }
        switch type {
        case "room.snapshot":
            isOpen = true
            if let room = value["payload"]?["room"] { onEvent?(.snapshot(room)) }
        case "room.ended":
            onEvent?(.ended)
        case "room.error":
            onEvent?(.error(value["payload"]?["message"]?.string ?? value["payload"]?["code"]?.string ?? "Room error"))
        default:
            break
        }
    }
}

// MARK: - Local audio session for a room
//
// Voice-chat session only (no camera — rooms are audio-only). There is no
// SFU client SDK in this build (assumption A5): the session makes the mic and
// speaker behave like a call, the server decides the media plane, and mute is
// enforced server-side via `room.mute` / `POST .../speakers/mute`.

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
