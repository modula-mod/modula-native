import SwiftUI
import UIKit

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

    static let morphKind = "adaptiveTab"
    static let morphKey = "strip"

    /// Arms the shared-element morph from the strip, then opens the route.
    /// Any adaptive strip state (video now, audio later) opens its origin
    /// through here so the strip expands into it instead of a plain push.
    /// Expands the strip itself into its origin. The system zoom could
    /// not start from the strip: the post route hides the tab bar, so the
    /// strip (the zoom source, outside the navigation stack) leaves the
    /// hierarchy as the push begins, and the zoom fell back to a card
    /// growing from elsewhere into the loading skeleton. Instead the
    /// shell draws AdaptiveTabMorphOverlay from the strip's own frame to
    /// full screen while the post is pushed without its own animation,
    /// then fades the expanded card onto the post, which shows the feed's
    /// cached post straight away rather than a skeleton.
    @MainActor static func morphOpen(_ route: AppRoute, navigation: NavigationCoordinator,
                                     session: AdaptiveTabVideoStore.Session?, reduceMotion: Bool) {
        let store = AdaptiveTabVideoStore.shared
        guard !reduceMotion, store.stripFrame.width > 0 else {
            navigation.open(route)
            return
        }
        store.beginMorph(session: session)
        // Draw the replica over the strip first, expand it from the strip's
        // frame to full screen over the current tab, then silently push the
        // post underneath once covered and fade the card onto the real post.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(24))
            withAnimation(.spring(response: 0.42, dampingFraction: 0.88)) {
                store.morphProgress = 1
            }
            try? await Task.sleep(for: .milliseconds(340))
            UIView.setAnimationsEnabled(false)
            navigation.open(route)
            DispatchQueue.main.async { UIView.setAnimationsEnabled(true) }
            try? await Task.sleep(for: .milliseconds(140))
            withAnimation(.easeOut(duration: 0.22)) { store.morphFading = true }
            try? await Task.sleep(for: .milliseconds(250))
            store.endMorph()
        }
    }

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
        // The mini video's AVPlayerLayer is a UIKit layer that ignores
        // clipShape; compositing first makes the capsule mask it too.
        .compositingGroup()
        .clipShape(Capsule())
        .animation(reduceMotion ? .easeInOut(duration: 0.18) : .spring(response: 0.38, dampingFraction: 0.82),
                   value: state)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("adaptiveTab.strip")
        // Adaptive tab: the strip's own frame is where its morph starts
        // (video now, an audio session later through the same morphOpen).
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
            AdaptiveTabVideoStore.shared.stripFrame = frame
        }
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
        guard let postID = session.post?.postID, !postID.isEmpty else { return }
        AdaptiveTabStrip.morphOpen(.post(postID, .root), navigation: app.navigation,
                                     session: session, reduceMotion: reduceMotion)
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
                    .clipShape(UnevenRoundedRectangle(
                        topLeadingRadius: AdaptiveTabStrip.height / 2,
                        bottomLeadingRadius: AdaptiveTabStrip.height / 2,
                        bottomTrailingRadius: 0,
                        topTrailingRadius: 0,
                        style: .continuous))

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

// MARK: Morph overlay (strip → origin)

/// Hosted by RootView above the tabs and the chrome. Draws the strip's
/// content in a card that grows from the strip's own frame to the whole
/// screen, then fades onto the pushed origin (the post for the mini
/// video; an audio session can reuse it later).
struct AdaptiveTabMorphOverlay: View {
    private var store: AdaptiveTabVideoStore { AdaptiveTabVideoStore.shared }

    var body: some View {
        // Read @Observable properties directly in body so SwiftUI registers
        // dependencies (reads inside GeometryReader's closure alone are missed).
        let morph = store.morph
        let t = store.morphProgress
        let fading = store.morphFading

        if let morph {
            GeometryReader { proxy in
                let container = proxy.frame(in: .global)
                let source = morph.source.offsetBy(dx: -container.minX, dy: -container.minY)
                let full = CGRect(origin: .zero, size: proxy.size)
                let rect = CGRect(
                    x: source.minX + (full.minX - source.minX) * t,
                    y: source.minY + (full.minY - source.minY) * t,
                    width: max(1, source.width + (full.width - source.width) * t),
                    height: max(1, source.height + (full.height - source.height) * t)
                )
                let radius = max(0, (source.height / 2) * (1 - t))
                ZStack(alignment: .topLeading) {
                    Color.clear
                    morphCard(morph, t: t)
                        .frame(width: rect.width, height: rect.height)
                        .compositingGroup()
                        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
                        .shadow(color: .black.opacity(0.22 * Double(t)), radius: 24, y: 8)
                        .offset(x: rect.minX, y: rect.minY)
                        .opacity(fading ? 0 : 1)
                }
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    @ViewBuilder
    private func morphCard(_ morph: AdaptiveTabVideoStore.Morph, t: CGFloat) -> some View {
        ZStack {
            Color.black
            if let session = morph.session, let player = session.controller.player {
                AdaptiveTabPlayerLayer(player: player, roundsLeadingCorners: false)
            }
            // The strip's title stays visible at the start and fades as
            // the card grows, so the motion reads as the strip expanding.
            if let session = morph.session {
                HStack(spacing: 10) {
                    Color.clear.frame(width: 64)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(session.post?.title ?? "")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 12)
                .opacity(Double(max(0, 1 - t * 3.0)))
            }
        }
    }
}
