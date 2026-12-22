import SwiftUI

// MARK: - Adaptive tab (the strip above the tab bar)
//
// One capsule in the row above the tab capsule, sharing that row with
// the blue +. It changes with what the person is doing, one state at a
// time, in this priority: a live audio room they joined, a video they
// started or unmuted that left the screen, otherwise nothing here (the
// existing Tools strip keeps its own place and functions).
//
// The glass is the shared system glass kit (`modulaGlass`), never drawn.

enum AdaptiveTabState: Equatable {
    case room(AudioRoomID)
    case video(AttachmentID)
    case none
}

struct AdaptiveTabStrip: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    private var video: AdaptiveTabVideoStore { AdaptiveTabVideoStore.shared }

    /// Height of the capsule: the + beside it is 52 pt.
    static let height: CGFloat = 52

    private var joinedRoom: AudioRoom? {
        guard app.audioRooms.isInRoom, let room = app.audioRooms.currentRoom else { return nil }
        // Inside the room itself the room's own controls are on screen.
        if case .audioRooms(.room(let id)) = app.navigation.currentRoute, id == room.id { return nil }
        return room
    }

    private var state: AdaptiveTabState {
        if let room = joinedRoom { return .room(room.id) }
        if let session = video.session { return .video(session.attachmentID) }
        return .none
    }

    var body: some View {
        Group {
            switch state {
            case .room:
                if let room = joinedRoom {
                    AdaptiveTabRoomContent(room: room)
                        .transition(.opacity)
                }
            case .video:
                if let session = video.session {
                    AdaptiveTabVideoContent(session: session)
                        .transition(.opacity)
                }
            case .none:
                EmptyView()
            }
        }
        .frame(height: Self.height)
        .frame(maxWidth: .infinity)
        .modulaGlass(in: Capsule(), interactive: false, neverClear: true)
        .clipShape(Capsule())
        .animation(reduceMotion ? .easeInOut(duration: 0.18) : .spring(response: 0.38, dampingFraction: 0.82),
                   value: state)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("adaptiveTab.strip")
    }

    /// Whether the strip has something to show right now.
    static func isActive(app: AppEnvironment) -> Bool {
        if app.audioRooms.isInRoom, let room = app.audioRooms.currentRoom {
            if case .audioRooms(.room(let id)) = app.navigation.currentRoute, id == room.id {
                // in the room
            } else {
                return true
            }
        }
        return AdaptiveTabVideoStore.shared.session != nil
    }
}

// MARK: Video

private struct AdaptiveTabVideoContent: View {
    let session: AdaptiveTabVideoStore.Session
    @Environment(AppEnvironment.self) private var app
    private var controller: ModulaVideoPlaybackController { session.controller }

    private var title: String { session.post?.title ?? "" }

    private var timeLeft: String? {
        guard controller.duration > 0 else { return nil }
        let remaining = max(0, Int((controller.duration * (1 - controller.progress)).rounded()))
        return String(format: "-%d:%02d", remaining / 60, remaining % 60)
    }

    private var subtitle: String {
        [timeLeft, session.post?.authorLine].compactMap { $0 }.joined(separator: " · ")
    }

    private var rateLabel: String {
        let r = controller.rate
        return abs(r - r.rounded()) < 0.01 ? "\(Int(r.rounded()))x" : String(format: "%gx", Double(r))
    }

    private var playing: Bool { controller.wantsPlayback }

    private func openSource() {
        guard let postID = session.post?.postID else { return }
        app.navigation.open(.post(postID, .root))
    }

    var body: some View {
        HStack(spacing: 10) {
            Button(action: openSource) {
                HStack(spacing: 10) {
                    ZStack {
                        Color.black
                        if let player = controller.player {
                            AdaptiveTabPlayerLayer(player: player)
                        }
                        Button {
                            controller.toggle()
                        } label: {
                            Image(systemName: playing ? "pause.fill" : "play.fill")
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(.white)
                                .shadow(color: .black.opacity(0.5), radius: 2)
                                .frame(width: 44, height: AdaptiveTabStrip.height)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(playing ? "Pause video" : "Play video")
                    }
                    .frame(width: 64, height: AdaptiveTabStrip.height)
                    .clipped()

                    VStack(alignment: .leading, spacing: 1) {
                        if !title.isEmpty {
                            Text(title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                        }
                        if !subtitle.isEmpty {
                            Text(subtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(["Video", title, subtitle].filter { !$0.isEmpty }.joined(separator: ", "))
            .accessibilityHint(session.post == nil ? "" : "Opens the post")

            Button {
                controller.cycleRate()
                HapticEngine.shared.play(.selection)
            } label: {
                Text(rateLabel)
                    .font(.footnote.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.primary)
                    .frame(minWidth: 32, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Playback speed \(rateLabel)")
            .accessibilityHint("Changes the speed")

            Button {
                AdaptiveTabVideoStore.shared.close()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 40, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.trailing, 4)
            .accessibilityLabel("Close mini video")
        }
    }
}

// MARK: Live audio room

private struct AdaptiveTabRoomContent: View {
    let room: AudioRoom
    @Environment(AppEnvironment.self) private var app

    private var hosts: [CallParty] {
        Array(([room.host] + room.coHosts).prefix(3))
    }

    private var listenersLine: String {
        let n = room.listenerCount
        let listeners = n == 1 ? "1 listener" : "\(n) listeners"
        return "\(room.host.name) · \(listeners)"
    }

    var body: some View {
        HStack(spacing: 10) {
            Button {
                app.navigation.open(.audioRooms(.room(room.id)))
            } label: {
                HStack(spacing: 10) {
                    HStack(spacing: -10) {
                        ForEach(Array(hosts.enumerated()), id: \.offset) { _, host in
                            ModulaRemoteImage(url: host.avatarURL, cacheKey: "avatar:\(host.id)", maximumPixelSize: 120) { phase in
                                if case .success(let image) = phase {
                                    Image(uiImage: image).resizable().scaledToFill()
                                } else {
                                    Circle().fill(Color.secondary.opacity(0.3))
                                        .overlay {
                                            Text(String(host.name.prefix(1)).uppercased())
                                                .font(.caption2.weight(.semibold))
                                        }
                                }
                            }
                            .frame(width: 30, height: 30)
                            .clipShape(Circle())
                        }
                    }
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 5) {
                            Image(systemName: "waveform")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.purple)
                                .accessibilityHidden(true)
                            Text(room.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                        }
                        Text(listenersLine)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.leading, 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Live audio room, \(room.title), \(listenersLine)")
            .accessibilityHint("Opens the room")

            Button {
                app.audioRooms.toggleMute()
            } label: {
                Image(systemName: app.audioRooms.isMuted ? "mic.slash.fill" : "mic.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.trailing, 4)
            .accessibilityLabel(app.audioRooms.isMuted ? "Unmute microphone" : "Mute microphone")
        }
    }
}
