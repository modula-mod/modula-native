import AVKit
import Observation
import SwiftUI
import UIKit

/// Shared playback surface for post video, story video, and reels.
/// Only the owner should keep a player attached; distant pages must call `release()`.
@MainActor @Observable
final class ModulaVideoPlaybackController {
    private(set) var state: MediaPlaybackState = .idle
    private(set) var player: AVPlayer?
    private(set) var progress: Double = 0
    /// Fraction of the item buffered ahead (0…1), published in ~2% steps.
    private(set) var buffered: Double = 0
    /// Every loaded range as a clamped fraction, gaps kept, for the
    /// full-screen timeline. `buffered` stays the furthest end for feed bars.
    private(set) var bufferedRanges: [ClosedRange<Double>] = []
    private(set) var duration: TimeInterval = 0
    /// Settings → Media → Video → "Start muted", then last in-session mute choice.
    private(set) var isMuted: Bool
    /// Playback rate (1 / 1.5 / 2). Persists for the lifetime of this controller.
    private(set) var rate: Float = 1
    var autoplayAllowed = true
    /// Full-screen viewer: reopen long videos where you left off (this device; last 40 videos).
    var resumesPosition = false
    /// What happens at the end of the item. Pause is the shared default
    /// (feed, stories, viewers); Reels asks for `.loop` unless auto-scroll
    /// is on, in which case the page owns the end and moves on.
    enum EndBehavior: Sendable { case pause, loop }
    var endBehavior: EndBehavior = .pause
    /// The sanitised reason the current item failed, when it did. Domain
    /// and code only — never a URL or anything from the error's userInfo.
    private(set) var failure: ModulaVideoFailure?
    /// The video track's real size once AVFoundation knows it, so a host
    /// can choose fill vs fit even when the payload sent no dimensions.
    private(set) var naturalSize: CGSize?
    /// Playback intent, kept apart from the visible state: a stalled or
    /// sheet-suspended video still wants to play, a tapped-to-pause one
    /// does not, and only the first resumes when the sheet closes.
    private(set) var wantsPlayback = false
    private(set) var hasPlaybackIntent = false
    /// Adaptive tab: the person started this video themselves (tap to
    /// play) or unmuted it. Muted autoplay never sets it, so only a video
    /// they chose moves into the mini strip when it leaves the screen.
    var adaptiveEngaged = false
    /// Adaptive tab: which feed/post video this controller plays, set by
    /// its surface, so a release from anywhere can hand it to the strip.
    var adaptiveAttachmentID: AttachmentID?
    var adaptivePost: AdaptiveVideoPostContext?
    private var isSuspended = false
    private var timeObserver: Any?
    private var observations: [NSKeyValueObservation] = []
    private var notificationTokens: [NSObjectProtocol] = []
    /// Bumped on every attach/release so a late callback from a recycled
    /// player or a previous item can never write this controller's state.
    private var attachGeneration = 0
    private(set) var lastURL: URL?
    /// A source that is not a URL (governed record media: an authenticated
    /// resource loader keyed by asset id). The identity is the asset bound
    /// to the account and epoch that could read it, and the rebuild makes
    /// a fresh item from the same source for a retry or the mini dock —
    /// the bytes still load through the source, so handing the video over
    /// never turns it into a bare URL. Nil for URL playback.
    @ObservationIgnored private(set) var itemPlaybackIdentity: AuthenticatedMediaPlaybackIdentity?
    @ObservationIgnored private(set) var itemRebuild: (@MainActor () -> AVPlayerItem)?

    init() {
        isMuted = Self.mutePreference()
    }

    /// The last mute choice anywhere in the app (falls back to Settings → "Start muted").
    nonisolated static func mutePreference(_ defaults: UserDefaults = .standard) -> Bool {
        if defaults.object(forKey: "modula.video.lastMuted") != nil {
            return defaults.bool(forKey: "modula.video.lastMuted")
        }
        return ModulaPreferences.videoStartsMuted
    }

    /// `durationHint` is the payload's own duration: shown until the item
    /// reports a real one, so a known length never reads 0:00, and an
    /// unknown one is never invented.
    func attach(url: URL, durationHint: TimeInterval? = nil) {
        guard player?.currentItem?.asset as? AVURLAsset == nil ||
                (player?.currentItem?.asset as? AVURLAsset)?.url != url else {
            if duration == 0, let durationHint, durationHint > 0 { duration = durationHint }
            return
        }
        ModulaSignpost.event("VideoAttach", url.isFileURL ? "file" : "stream")
        // Speed: a pre-rolled item (Reels neighbours), so swiping to the
        // next reel doesn't pay for asset setup on the main thread.
        attach(
            item: ModulaPlayerPool.shared.takeItem(for: url), isFileURL: url.isFileURL,
            durationHint: durationHint, resumeURL: url
        )
        lastURL = url
    }

    /// Attaches an item whose bytes come from a source, not a URL — the
    /// authenticated resource loader behind governed record media, whose
    /// custom-scheme asset names an asset id and carries no credential.
    /// Everything after the item (stalls, failure, seek, speed, captions,
    /// PiP, the dock) is the shared controller, unchanged.
    func attach(
        item: AVPlayerItem, identity: AuthenticatedMediaPlaybackIdentity,
        rebuild: @escaping @MainActor () -> AVPlayerItem,
        durationHint: TimeInterval? = nil
    ) {
        // The exact identity, account and epoch included: the same asset
        // under another session never early-returns onto this item.
        if itemPlaybackIdentity == identity, player != nil {
            if duration == 0, let durationHint, durationHint > 0 { duration = durationHint }
            return
        }
        ModulaSignpost.event("VideoAttach", "authenticated")
        attach(item: item, isFileURL: false, durationHint: durationHint, resumeURL: nil)
        itemPlaybackIdentity = identity
        itemRebuild = rebuild
        lastURL = nil
        // PiP can outlive this controller, so the player itself carries
        // the identity an account change closes it by.
        if let player { ModulaPiP.shared.bind(player, to: identity) }
    }

    private func attach(
        item: AVPlayerItem, isFileURL: Bool, durationHint: TimeInterval?, resumeURL: URL?
    ) {
        release()
        attachGeneration += 1
        let generation = attachGeneration
        // A recycled AVPlayer from the shared pool, so an attach doesn't
        // pay for player setup on the main thread.
        let next = ModulaPlayerPool.shared.borrow()
        next.replaceCurrentItem(with: item)
        // Local files start immediately; streams keep stall protection.
        next.automaticallyWaitsToMinimizeStalling = !isFileURL
        next.actionAtItemEnd = .pause
        // Fix: neighbour reels/cards were created before you unmuted, so swiping to the next one
        // started it muted again. Every attach picks up the latest app-wide choice.
        isMuted = Self.mutePreference()
        next.isMuted = isMuted
        // Bug fix: assigning `rate` here *started* playback on attach (AVPlayer.rate > 0 == playing), so
        // pages that only attached (off-screen neighbours, autoplay disabled) played audio/decoded video
        // in the background. `defaultRate` is the rate `play()` will use.
        next.defaultRate = rate
        if resumesPosition, let resumeURL,
           let seconds = ModulaPlaybackPositions.position(for: resumeURL) {
            next.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .positiveInfinity)
            ModulaToastCenter.shared.show("Resumed at \(ModulaPlaybackPositions.clock(seconds))", symbol: "play.circle")
        }
        player = next
        if let durationHint, durationHint > 0 { duration = durationHint }
        state = .preparing
        // Every signal AVFoundation gives, not just a failed status: the
        // item's own error (discarded before, so a dead stream read as a
        // blank 0:00 page), time control (playing vs waiting for data),
        // buffer emptiness, a stall, a failure to reach the end, and the
        // end itself for looping.
        observations = [
            item.observe(\.status, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor in self?.itemChanged(generation: generation) }
            },
            item.observe(\.isPlaybackBufferEmpty, options: [.new]) { [weak self] _, _ in
                Task { @MainActor in self?.refreshState(generation: generation) }
            },
            item.observe(\.isPlaybackLikelyToKeepUp, options: [.new]) { [weak self] _, _ in
                Task { @MainActor in self?.refreshState(generation: generation) }
            },
            item.observe(\.tracks, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor in self?.itemChanged(generation: generation) }
            },
            next.observe(\.timeControlStatus, options: [.new]) { [weak self] _, _ in
                Task { @MainActor in self?.refreshState(generation: generation) }
            },
        ]
        let centre = NotificationCenter.default
        notificationTokens = [
            centre.addObserver(forName: AVPlayerItem.playbackStalledNotification, object: item, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.refreshState(generation: generation) }
            },
            centre.addObserver(forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: item, queue: .main) { [weak self] note in
                let error = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
                Task { @MainActor in self?.fail(error, generation: generation) }
            },
            centre.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.itemEnded(generation: generation) }
            },
        ]
        timeObserver = next.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main) { [weak self, weak next] time in
            guard let self, let next else { return }
            Task { @MainActor in
                guard generation == self.attachGeneration else { return }
                let total = next.currentItem?.duration.seconds ?? 0
                let reported = total.isFinite ? max(0, total) : 0
                // A real duration wins; an unreported one never erases the
                // payload's own length back to 0:00.
                if reported > 0, reported != self.duration { self.duration = reported }
                let duration = self.duration
                let progress = duration > 0 ? min(max(time.seconds / duration, 0), 1) : 0
                if progress != self.progress { self.progress = progress }
                if duration > 0, let loaded = next.currentItem?.loadedTimeRanges {
                    let ranges = ModulaVideoPlayerLogic.normalizedRanges(
                        loaded.map { (start: $0.timeRangeValue.start.seconds,
                                      duration: $0.timeRangeValue.duration.seconds) },
                        duration: duration)
                    if ranges != self.bufferedRanges { self.bufferedRanges = ranges }
                    if let end = ranges.map(\.upperBound).max(),
                       abs(end - self.buffered) >= 0.02 || (end >= 0.999 && self.buffered < 0.999) {
                        self.buffered = end
                    }
                }
                self.refreshState(generation: generation)
            }
        }
    }

    private func itemChanged(generation: Int) {
        guard generation == attachGeneration, let item = player?.currentItem else { return }
        if item.status == .failed {
            fail(item.error, generation: generation)
            return
        }
        if naturalSize == nil,
           let track = item.tracks.first(where: { $0.assetTrack?.mediaType == .video })?.assetTrack {
            let size = track.naturalSize.applying(track.preferredTransform)
            let resolved = CGSize(width: abs(size.width), height: abs(size.height))
            if resolved.width > 0, resolved.height > 0 { naturalSize = resolved }
        }
        let reported = item.duration.seconds
        if reported.isFinite, reported > 0 { duration = reported }
        refreshState(generation: generation)
    }

    private func fail(_ error: Error?, generation: Int) {
        guard generation == attachGeneration, player != nil else { return }
        failure = ModulaVideoFailure(error)
        wantsPlayback = false
        isSuspended = false
        player?.pause()
        state = .failed
        ModulaSignpost.event("VideoFailed", failure?.diagnostic ?? "unknown")
    }

    private func itemEnded(generation: Int) {
        guard generation == attachGeneration, let player else { return }
        guard endBehavior == .loop, wantsPlayback, !isSuspended, failure == nil else {
            // Auto-scroll hosts move on from their own end observer; every
            // other surface simply stops, honestly paused at the end.
            if endBehavior == .pause { wantsPlayback = false }
            refreshState(generation: generation)
            return
        }
        player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
            Task { @MainActor in
                guard let self, finished, generation == self.attachGeneration,
                      self.wantsPlayback, !self.isSuspended else { return }
                self.progress = 0
                self.player?.play()
                self.player?.rate = self.rate
                self.refreshState(generation: generation)
            }
        }
    }

    private func refreshState(generation: Int) {
        guard generation == attachGeneration else { return }
        guard let player else { state = .idle; return }
        if isScrubbing { return }
        let item = player.currentItem
        let next = MediaPlaybackState.resolve(
            hasPlayer: true,
            failed: failure != nil || item?.status == .failed,
            itemReady: item?.status == .readyToPlay,
            wantsPlayback: wantsPlayback,
            isSuspended: isSuspended,
            hasPlaybackIntent: hasPlaybackIntent,
            timeControlPlaying: player.timeControlStatus == .playing,
            waitingForData: player.timeControlStatus == .waitingToPlayAtSpecifiedRate
                || item?.isPlaybackBufferEmpty == true
        )
        if next != state { state = next }
    }

    private func refreshState() { refreshState(generation: attachGeneration) }

    /// Reload a URL after a failed load (error state "Try again"). Hosts
    /// that can re-read the server first (Reels) pass the fresh URL, so a
    /// retry is never just the same dead address asked twice.
    func retry(url freshURL: URL? = nil, durationHint: TimeInterval? = nil) {
        let known = durationHint ?? (duration > 0 ? duration : nil)
        // A source-backed item retries through its own source; its
        // custom-scheme URL alone could load nothing.
        if freshURL == nil, let identity = itemPlaybackIdentity, let rebuild = itemRebuild {
            release()
            attach(item: rebuild(), identity: identity, rebuild: rebuild, durationHint: known)
            play()
            return
        }
        guard let url = freshURL ?? lastURL else { return }
        release()
        attach(url: url, durationHint: known)
        play()
    }

    /// The URL actually loaded (downloaded file or stream), for handing off to the dock.
    var currentURL: URL? { (player?.currentItem?.asset as? AVURLAsset)?.url }
    var currentSeconds: Double {
        let t = player?.currentTime().seconds ?? 0
        return t.isFinite ? max(0, t) : 0
    }

    /// Seek to an absolute time then play (dock hand-off keeps the viewer's position).
    func start(at seconds: Double) {
        guard let player else { return }
        if seconds > 0.5 {
            player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .positiveInfinity) { [weak self] _ in
                Task { @MainActor in self?.play() }
            }
        } else {
            play()
        }
    }

    func play() {
        guard let player, failure == nil else { return }
        wantsPlayback = true
        hasPlaybackIntent = true
        isSuspended = false
        applyRememberedPreferencesIfNeeded()
        // Sound on → a `.playback` session so audio survives the silent switch and PiP is possible.
        if !isMuted {
            ModulaPiP.activatePlaybackSession(mixing: false)
            // One sound-on video at a time: starting another pauses the mini player.
            let dock = ModulaVideoDock.shared.controller
            if dock !== self, dock.wantsPlayback { dock.pause() }
        }
        player.play()
        player.rate = rate
        // Not `.playing` yet: only AVFoundation moving frames earns that.
        refreshState()
    }

    /// A person's pause. Nothing resumes this but the person.
    func pause() {
        guard player != nil else { return }
        wantsPlayback = false
        hasPlaybackIntent = true
        isSuspended = false
        player?.pause()
        refreshState()
    }

    /// A sheet, the background, or paging away. Intent is kept, so
    /// `resumeIfWanted()` restarts exactly what was playing — and never
    /// what the person had paused.
    func suspend() {
        guard player != nil, failure == nil else { return }
        isSuspended = true
        player?.pause()
        refreshState()
    }

    func resumeIfWanted() {
        guard player != nil else { return }
        let wanted = wantsPlayback
        isSuspended = false
        if wanted { play() } else { refreshState() }
    }

    func toggle() {
        if wantsPlayback { pause() } else { play(); adaptiveEngaged = true }
    }

    /// Mute for a declared muted autoplay, without recording it as the
    /// person's own choice the way `toggleMute()` does.
    func setMutedForAutoplay() {
        isMuted = true
        player?.isMuted = true
    }

    func toggleMute() {
        isMuted.toggle()
        if !isMuted { adaptiveEngaged = true }
        player?.isMuted = isMuted
        if !isMuted, wantsPlayback { ModulaPiP.activatePlaybackSession(mixing: false) }
        UserDefaults.standard.set(isMuted, forKey: "modula.video.lastMuted")
    }

    /// Seek to a normalised progress 0…1. Keeps play/pause state (the state from before a scrub, if scrubbing).
    func seek(to fraction: Double) {
        guard let player, duration > 0 else { endScrub(); return }
        let clamped = min(max(fraction, 0), 1)
        let target = CMTime(seconds: duration * clamped, preferredTimescale: 600)
        let wasPlaying = scrubWasPlaying ?? wantsPlayback
        endScrub()
        progress = clamped
        player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
            Task { @MainActor in
                // Bug fix: a seek superseded by a newer one completes with finished == false; it used to
                // resume playback mid-drag. Only the seek that actually landed restores play.
                guard let self, finished else { return }
                self.progress = clamped
                if wasPlaying { self.play() } else { self.refreshState() }
            }
        }
    }

    // MARK: Live scrubbing (the frame under your finger, like Photos)

    private var scrubWasPlaying: Bool?
    private var scrubInFlight = false
    // Round 12 (see ModulaVideoPlaybackExtras): remembered speed (feed) and captions, applied once per video.
    @ObservationIgnored var preferencesApplied = false
    @ObservationIgnored var remembersRate = false
    /// Whether the current video has a captions track (nil until known).
    var hasCaptions: Bool?
    /// Find 418: a quality choice for this adaptive stream only; nil
    /// follows Settings. Reset on release, never a hidden global.
    var streamQuality: ModulaPreferences.VideoQuality?

    var isAdaptiveStream: Bool { ModulaVideoStreamLogic.isAdaptiveStream(lastURL) }

    func setStreamQuality(_ quality: ModulaPreferences.VideoQuality) {
        guard isAdaptiveStream, let item = player?.currentItem else { return }
        streamQuality = quality
        // Data saver still wins inside peakBitRate (find 421).
        item.preferredPeakBitRate = ModulaPlayerPool.peakBitRate(
            quality: quality, expensiveNetwork: NetworkConditions.shared.isExpensive,
            dataSaver: ModulaPreferences.dataSaver)
    }
    private var pendingScrub: Double?
    var isScrubbing: Bool { scrubWasPlaying != nil }

    /// Called on every drag tick: pauses once, then shows the nearest frame with a tolerant seek. Only one
    /// seek is in flight; ticks that arrive meanwhile collapse into the latest position (no seek pile-up).
    /// Finish with `seek(to:)`, which lands precisely and restores play/pause.
    func scrub(to fraction: Double) {
        guard let player, duration > 0 else { return }
        if scrubWasPlaying == nil {
            scrubWasPlaying = wantsPlayback
            player.pause()
        }
        let clamped = min(max(fraction, 0), 1)
        progress = clamped
        if scrubInFlight { pendingScrub = clamped; return }
        performScrub(clamped)
    }

    private func performScrub(_ fraction: Double) {
        guard let player, duration > 0 else { scrubInFlight = false; return }
        scrubInFlight = true
        let tolerance = CMTime(seconds: 0.25, preferredTimescale: 600)
        player.seek(to: CMTime(seconds: duration * fraction, preferredTimescale: 600),
                    toleranceBefore: tolerance, toleranceAfter: tolerance) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                if self.isScrubbing, let next = self.pendingScrub {
                    self.pendingScrub = nil
                    self.performScrub(next)
                } else {
                    self.scrubInFlight = false
                }
            }
        }
    }

    private func endScrub() {
        scrubWasPlaying = nil
        pendingScrub = nil
    }

    /// Relative seek in seconds (keyboard / accessibility skip).
    func skip(by seconds: Double) {
        guard duration > 0 else { return }
        seek(to: min(max((currentSeconds + seconds) / duration, 0), 1))
    }

    /// Cycle 1x → 1.5x → 2x → 1x. Applies immediately if playing.
    func cycleRate() -> Float {
        let next: Float
        switch rate {
        case ..<1.25: next = 1.5
        case ..<1.75: next = 2
        default: next = 1
        }
        rate = next
        if wantsPlayback, !isSuspended { player?.rate = next }
        return next
    }

    func setRate(_ value: Float) {
        // Never an unvalidated rate: a stored or caller value outside a
        // sane playback range falls back to normal speed.
        let validated: Float = value.isFinite && value >= 0.25 && value <= 2 ? value : 1
        rate = validated
        player?.defaultRate = validated
        if wantsPlayback, !isSuspended { player?.rate = validated }
    }

    /// From the last frame back to the start, playing, at the chosen rate.
    func replay() {
        guard let player, failure == nil else { return }
        player.seek(to: .zero, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
            Task { @MainActor in
                guard let self, finished else { return }
                self.progress = 0
                self.play()
            }
        }
    }

    func release() {
        // Adaptive tab: the mini strip is playing this very player, so a
        // surface letting go (scrolled away, left the post) must not
        // recycle it. Closing the strip releases it for real.
        if AdaptiveTabVideoStore.shared.isHolding(self) { return }
        if let adaptiveAttachmentID {
            AdaptiveTabVideoStore.shared.handOffIfEligible(
                controller: self, attachmentID: adaptiveAttachmentID, post: adaptivePost, aspect: 16.0 / 9.0)
            if AdaptiveTabVideoStore.shared.isHolding(self) { return }
        }
        AdaptiveTabVideoStore.shared.forget(self)
        // URL-keyed local positions are for URL playback only; a governed
        // asset's custom-scheme identity is never written there.
        if resumesPosition, itemPlaybackIdentity == nil, let url = currentURL {
            ModulaPlaybackPositions.record(currentSeconds, duration: duration, for: url)
        }
        itemPlaybackIdentity = nil
        itemRebuild = nil
        attachGeneration += 1
        if let timeObserver, let player { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        observations.forEach { $0.invalidate() }
        observations = []
        notificationTokens.forEach { NotificationCenter.default.removeObserver($0) }
        notificationTokens = []
        // A player showing in Picture in Picture keeps playing after its cell scrolls away;
        // ModulaPiP recycles it once PiP stops.
        if let player {
            if ModulaPiP.shared.isActive(player) {
                // The governed identity stays registered with PiP, so an
                // account change can still close what this controller no
                // longer holds.
                ModulaPiP.shared.recycleWhenStopped(player)
            } else {
                ModulaPiP.shared.unbind(player)
                ModulaPlayerPool.shared.recycle(player)
            }
        }
        player = nil
        state = .idle
        progress = 0
        duration = 0
        buffered = 0   // bug fix: the next video showed the previous one's buffer bar
        bufferedRanges = []
        preferencesApplied = false
        hasCaptions = nil
        streamQuality = nil
        scrubWasPlaying = nil
        pendingScrub = nil
        scrubInFlight = false
        failure = nil
        naturalSize = nil
        wantsPlayback = false
        hasPlaybackIntent = false
        isSuspended = false
    }
}

/// Tap ownership, decided structurally rather than by a guard inside a
/// handler. A child tap recogniser that does nothing still sits over the
/// surface and can take the tap from a host's single/double-tap gesture,
/// so when the host owns taps the player installs no content shape and
/// no recogniser at all and takes no hits. Controls a host draws as
/// siblings of the player (the data-saver gate) are outside this view
/// and keep working; the player's own chrome is host-drawn in that mode.
private struct ModulaVideoTapOwnership: ViewModifier {
    let handlesTap: Bool
    let action: () -> Void

    func body(content: Content) -> some View {
        if handlesTap {
            content
                .contentShape(Rectangle())
                .onTapGesture(perform: action)
        } else {
            content.allowsHitTesting(false)
        }
    }
}

struct ModulaVideoPlayer: View {
    let resource: MediaResource
    var isActive: Bool
    var controller: ModulaVideoPlaybackController
    var fallbackPoster: UIImage? = nil
    var onToggle: (() -> Void)? = nil
    /// Built-in play glyph + progress capsule (immersive cards draw their own).
    var showsChrome = true
    /// Round 12 memory: hand the player back to the pool when the cell scrolls away (feed cells that
    /// own their controller); the position is kept in memory so scrolling back carries on.
    var releasesOffscreen = false
    /// How the layer fits its bounds. Feed and cards keep aspect-fit;
    /// a full-screen host that knows the real ratio may ask for fill.
    var gravity: AVLayerVideoGravity = .resizeAspect
    /// False when the host owns every video gesture (Reels: tap, double
    /// tap, hold and long press live in one place, so a tap is never
    /// claimed twice). False installs no tap recogniser and takes no
    /// hits at all (see `ModulaVideoTapOwnership`), so the host must
    /// draw its own chrome, as Reels does with `showsChrome: false`.
    var handlesTap = true
    /// False when the host draws the poster itself (Reels: poster first,
    /// blurred backdrop for extreme ratios, never a black camera icon).
    var showsPoster = true
    /// Post media: poster fits (never crops) and loads under a v2 key,
    /// because the v1 disk entry may hold 480 px thumbnail bytes.
    var preservesPosterAspect = false
    /// Reels paging: keep the suspended player's last frame mounted
    /// while the page is a neighbour. Dropping the layer the moment
    /// paging made another page active flashed the poster -- or, with
    /// no poster, a blank colour gradient -- mid-swipe.
    var keepsLayerWhenInactive = false

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if showsPoster { poster }
            if let player = controller.player, isActive || keepsLayerWhenInactive, resource.canPlayVideo {
                // Speed: a bare AVPlayerLayer instead of AVKit's VideoPlayer (no hidden transport
                // controls, gesture recognisers or Now Playing chrome per feed cell). The layer stays
                // transparent until the first frame is ready, so the poster shows instead of black.
                ModulaPlayerLayerView(player: player, gravity: gravity, autoPiP: !controller.isMuted && controller.wantsPlayback)
                    .allowsHitTesting(false)
                    .opacity(controller.state == .idle ? 0 : 1)
            }
            if showsChrome, controller.state == .paused || controller.state == .ready || !isActive {
                Image(systemName: "play.fill")
                    .font(.system(size: 36, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(18)
                    .background(.black.opacity(0.35), in: Circle())
                    .opacity(controller.state == .playing ? 0 : 1)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            if showsChrome, controller.player != nil, isActive {
                VStack {
                    Spacer()
                    HStack(spacing: 8) {
                        // Round 12: drag to scrub (live frame + time bubble) instead of a read-only bar.
                        ModulaVideoScrubBar(controller: controller)
                        // No time at all until a real duration is known.
                        if controller.duration > 0 {
                            Text(timeLabel)
                                .font(.caption2.monospacedDigit().weight(.semibold))
                                .foregroundStyle(.white)
                        }
                        Button {
                            controller.toggleMute()
                        } label: {
                            Image(systemName: controller.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.white)
                        .accessibilityLabel(controller.isMuted ? "Unmute video" : "Mute video")
                        Menu {
                            // Round 12: speed and captions, remembered for the next video.
                            Picker(selection: Binding(get: { controller.rate }, set: { rate in
                                controller.setRememberedRate(rate)
                                HapticEngine.shared.play(.selection)
                            })) {
                                ForEach(ModulaVideoRateMemory.rates, id: \.self) { rate in
                                    Text(ModulaVideoRateMemory.label(rate)).tag(rate)
                                }
                            } label: {
                                Label("Speed · \(ModulaVideoRateMemory.label(controller.rate))", systemImage: "gauge.with.needle")
                            }
                            .pickerStyle(.menu)
                            if ModulaVideoStreamLogic.showsCaptionsControl(hasCaptions: controller.hasCaptions) {
                                Toggle(isOn: Binding(get: { ModulaVideoCaptions.effective }, set: { controller.setCaptions($0) })) {
                                    Label("Captions", systemImage: "captions.bubble")
                                }
                            }
                            // Find 418: only an adaptive (HLS) stream has
                            // variants to choose between, and Data saver
                            // caps it regardless, so the picker appears
                            // exactly where it can change the bytes.
                            if controller.isAdaptiveStream, !ModulaPreferences.dataSaver {
                                Picker(selection: Binding(
                                    get: { controller.streamQuality ?? ModulaPreferences.videoQuality },
                                    set: { controller.setStreamQuality($0) })) {
                                    Text("Auto").tag(ModulaPreferences.VideoQuality.auto)
                                    Text("Data saver").tag(ModulaPreferences.VideoQuality.saver)
                                    Text("High").tag(ModulaPreferences.VideoQuality.high)
                                } label: {
                                    Label("Quality", systemImage: "film")
                                }
                                .pickerStyle(.menu)
                            }
                            Divider()
                            Button("Mini player", systemImage: "rectangle.inset.bottomright.filled") {
                                ModulaVideoDock.shared.dock(from: controller, title: resource.altText ?? "Video", aspect: resourceAspect)
                            }
                            if ModulaPiP.isSupported {
                                Button("Picture in Picture", systemImage: "pip.enter") { ModulaPiP.shared.start(controller.player) }
                            }
                        } label: {
                            Image(systemName: "ellipsis").frame(width: 44, height: 44).contentShape(Rectangle())
                        }
                        .foregroundStyle(.white)
                        .accessibilityLabel("Video options")
                        .accessibilityHint("Speed, captions, mini player or Picture in Picture")
                    }
                    .padding(.horizontal, 10)
                    .background(.black.opacity(0.35), in: Capsule())
                    .padding(8)
                }
            }
        }
        .modifier(ModulaVideoTapOwnership(handlesTap: handlesTap) {
            guard isActive, resource.canPlayVideo else { return }
            controller.toggle()
            if controller.wantsPlayback, ModulaPreferences.hapticOnPlay {
                HapticEngine.shared.play(.lightImpact)
            }
            onToggle?()
        })
        .onChange(of: isActive) { _, active in
            if active { activate() } else { controller.suspend() }
        }
        .onChange(of: resource.url) { _, _ in
            if isActive { activate() }
        }
        .onChange(of: scenePhase) { _, phase in
            // Leave a sound-on video playing so iOS can start Picture in Picture automatically;
            // ModulaPiP pauses it if PiP didn't start shortly after backgrounding.
            if phase != .active, !ModulaPiP.shared.keepsAlive(controller.player) { controller.suspend() }
            if phase == .active, isActive { controller.resumeIfWanted() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .modulaPauseBackgroundVideo)) { _ in
            if !ModulaPiP.shared.isActive(controller.player) { controller.suspend() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            // Low Power Mode switched on mid-scroll: honour "Pause autoplay in Low Power Mode".
            if controller.wantsPlayback,
               !ModulaPreferences.allowsVideoAutoplay(systemReduceMotion: reduceMotion) {
                controller.pause()
            }
        }
        .onDisappear {
            guard !ModulaPiP.shared.isActive(controller.player) else { return }
            controller.suspend()
            // Round 12 memory: off-screen feed cells give their player and decoded buffers back.
            if releasesOffscreen, let url = controller.currentURL {
                ModulaFeedVideoResume.remember(controller.currentSeconds, duration: controller.duration, for: url)
                controller.release()
            }
        }
        .onAppear { if isActive { activate() } }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(.startsMediaSession)
        .accessibilityAction(named: controller.wantsPlayback ? "Pause" : "Play") {
            controller.toggle()
        }
    }

    @ViewBuilder
    private var poster: some View {
        if let fallbackPoster {
            posterImage(fallbackPoster)
        } else if let posterURL = resource.posterURL ?? (resource.kind == .image ? resource.url : nil) {
            // Speed: posters are shown on a ~390 pt card. 800 px for fill
            // surfaces; post media decodes the 1,280 px preview it loaded.
            ModulaRemoteImage(url: posterURL, cacheKey: preservesPosterAspect ? "media:\(resource.id):poster-v2" : "media:\(resource.id):poster", maximumPixelSize: preservesPosterAspect ? 1_280 : 800) { phase in
                switch phase {
                case .success(let image):
                    posterImage(image)
                default:
                    posterPlaceholder
                }
            }
        } else {
            posterPlaceholder
        }
    }

    @ViewBuilder
    private func posterImage(_ image: UIImage) -> some View {
        if preservesPosterAspect {
            Image(uiImage: image).resizable().scaledToFit()
        } else {
            Image(uiImage: image).resizable().scaledToFill()
        }
    }

    private var posterPlaceholder: some View {
        ZStack {
            Color.black
            Image(systemName: "video").font(.largeTitle).foregroundStyle(.white.opacity(0.32))
        }
    }

    private func activate() {
        guard resource.canPlayVideo, let url = resource.url else { return }
        controller.remembersRate = releasesOffscreen
        let alreadyAttached = controller.currentURL == url
        controller.attach(url: url, durationHint: resource.duration)
        if releasesOffscreen, let current = controller.currentURL, let seconds = ModulaFeedVideoResume.take(current) {
            controller.seek(seconds: seconds)
        }
        // Returning to a video the person already decided about — a sheet
        // closed, the app came back, the page paged back — resumes only
        // what was playing. A tapped pause is never overridden by autoplay.
        if alreadyAttached, controller.hasPlaybackIntent {
            controller.resumeIfWanted()
            return
        }
        if controller.autoplayAllowed,
           ModulaPreferences.allowsVideoAutoplay(systemReduceMotion: reduceMotion) {
            // Reduce Motion, Settings → Battery & Data (Low Power / Data saver / extra
            // motion reduction) decide whether feed video starts on its own.
            controller.play()
        }
    }

    private var resourceAspect: CGFloat {
        guard let d = resource.dimensions, d.width > 0, d.height > 0 else { return 16.0 / 9.0 }
        return CGFloat(d.width) / CGFloat(d.height)
    }

    private var accessibilityLabel: String {
        let duration: String
        if let value = resource.duration {
            duration = "Duration \(Int(value.rounded())) seconds"
        } else {
            duration = "Video"
        }
        return [resource.altText, duration].compactMap { $0 }.joined(separator: ", ")
    }

    private var timeLabel: String {
        let remaining = max(0, Int((controller.duration * (1 - controller.progress)).rounded()))
        return String(format: "-%d:%02d", remaining / 60, remaining % 60)
    }
}


/// Lightweight AVPlayerLayer host shared by feed, story and reel video.
struct ModulaPlayerLayerView: UIViewRepresentable {
    let player: AVPlayer
    var gravity: AVLayerVideoGravity = .resizeAspect
    /// Arm "start PiP automatically when the app goes to the background" for this layer.
    var autoPiP = false

    func makeUIView(context: Context) -> PlayerLayerUIView {
        let view = PlayerLayerUIView()
        view.isUserInteractionEnabled = false
        view.backgroundColor = .clear
        view.playerLayer.videoGravity = gravity
        view.attach(player)
        view.setAutoPiP(autoPiP)
        return view
    }

    func updateUIView(_ view: PlayerLayerUIView, context: Context) {
        if view.playerLayer.player !== player { view.attach(player) }
        if view.playerLayer.videoGravity != gravity { view.playerLayer.videoGravity = gravity }
        view.setAutoPiP(autoPiP)
    }

    static func dismantleUIView(_ view: PlayerLayerUIView, coordinator: ()) {
        // In PiP: keep the layer (and its player) alive until PiP stops.
        if ModulaPiP.shared.isActive(view.playerLayer.player) {
            ModulaPiP.shared.retainUntilStopped(view)
            return
        }
        view.detach()
    }

    final class PlayerLayerUIView: UIView {
        override static var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
        private var readyObservation: NSKeyValueObservation?
        private(set) var pip: AVPictureInPictureController?

        func setAutoPiP(_ armed: Bool) {
            guard let pip else { return }
            // Two layers can show one player (dock tile + expanded); the visible, most recently
            // updated one owns PiP so closing the other doesn't leave the player unregistered.
            if let player = playerLayer.player { ModulaPiP.shared.register(pip, for: player) }
            let want = armed && ModulaPiP.autoStartEnabled
            if pip.canStartPictureInPictureAutomaticallyFromInline != want {
                pip.canStartPictureInPictureAutomaticallyFromInline = want
            }
        }

        func attach(_ player: AVPlayer) {
            playerLayer.player = player
            if pip == nil, ModulaPiP.isSupported {
                let controller = AVPictureInPictureController(playerLayer: playerLayer)
                controller?.delegate = ModulaPiP.shared
                pip = controller
            }
            if let pip { ModulaPiP.shared.register(pip, for: player) }
            playerLayer.opacity = playerLayer.isReadyForDisplay ? 1 : 0
            readyObservation = playerLayer.observe(\.isReadyForDisplay, options: [.new]) { [weak self] layer, _ in
                let ready = layer.isReadyForDisplay
                Task { @MainActor [weak self] in self?.applyReady(ready) }
            }
        }

        private func applyReady(_ ready: Bool) {
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.18)
            playerLayer.opacity = ready ? 1 : 0
            CATransaction.commit()
            if ready { ModulaSignpost.event("VideoFirstFrame") }
        }

        func detach() {
            readyObservation = nil
            if let player = playerLayer.player { ModulaPiP.shared.unregister(for: player, pip: pip) }
            playerLayer.player = nil
        }
    }
}


/// Recycles a few AVPlayers and pre-rolls the next/previous reel's item.
/// AVPlayer creation + first item setup is the visible cost when a reel page becomes active; with
/// the pool the active page reuses a warm player and (for neighbours) an item whose asset keys
/// are already loaded.
@MainActor
final class ModulaPlayerPool {
    static let shared = ModulaPlayerPool()
    private var idle: [AVPlayer] = []
    private var prepared: [URL: AVPlayerItem] = [:]
    private var preparedOrder: [URL] = []
    static let maxIdlePlayers = 3
    static let maxPreparedItems = 3

    private init() {}

    var idleCount: Int { idle.count }
    var preparedCount: Int { prepared.count }

    func borrow() -> AVPlayer {
        if let player = idle.popLast() { return player }
        return AVPlayer()
    }

    func recycle(_ player: AVPlayer) {
        player.pause()
        player.replaceCurrentItem(with: nil)
        guard idle.count < Self.maxIdlePlayers, !idle.contains(where: { $0 === player }) else { return }
        idle.append(player)
    }

    /// Starts loading `url`'s asset so a later `takeItem(for:)` is ready to play.
    func prepare(_ url: URL) {
        guard prepared[url] == nil else { return }
        let item = Self.makeItem(url)
        prepared[url] = item
        preparedOrder.append(url)
        while preparedOrder.count > Self.maxPreparedItems {
            let evicted = preparedOrder.removeFirst()
            prepared[evicted] = nil
        }
        ModulaSignpost.event("VideoPrepare", url.isFileURL ? "file" : "stream")
    }

    func takeItem(for url: URL) -> AVPlayerItem {
        if let item = prepared.removeValue(forKey: url) {
            preparedOrder.removeAll { $0 == url }
            // An item can be attached to one player only; a used/failed one is rebuilt.
            if item.status != .failed { return item }
        }
        return Self.makeItem(url)
    }

    /// Memory: pre-rolled items hold buffered video; once the app is in the background they will be
    /// stale by the time the user returns, so let them go (PiP keeps its own, already-attached item).
    func releasePrepared() {
        prepared.removeAll()
        preparedOrder.removeAll()
    }

    func drain() {
        idle.removeAll()
        prepared.removeAll()
        preparedOrder.removeAll()
    }

    private static func makeItem(_ url: URL) -> AVPlayerItem {
        let asset = AVURLAsset(url: url)
        let item = AVPlayerItem(asset: asset, automaticallyLoadedAssetKeys: [.isPlayable, .duration, .tracks])
        // Speed: start on a short buffer (remote streams) instead of AVFoundation's large default.
        item.preferredForwardBufferDuration = url.isFileURL ? 0 : 2.5
        // Settings → Media → Video → Playback quality now applies to adaptive streams: Data saver caps the
        // bitrate, Auto caps it on cellular / Low Data Mode, High is uncapped. Local files are unaffected.
        if !url.isFileURL {
            item.preferredPeakBitRate = peakBitRate(quality: ModulaPreferences.videoQuality,
                                                    expensiveNetwork: NetworkConditions.shared.isExpensive,
                                                    dataSaver: ModulaPreferences.dataSaver)
        }
        return item
    }

    /// Bits per second for `preferredPeakBitRate` (0 = no cap).
    nonisolated static func peakBitRate(quality: ModulaPreferences.VideoQuality, expensiveNetwork: Bool, dataSaver: Bool) -> Double {
        if dataSaver { return 800_000 }
        switch quality {
        case .high: return 0
        case .saver: return 800_000
        case .auto: return expensiveNetwork ? 2_500_000 : 0
        }
    }
}


extension Notification.Name {
    /// Backgrounded with a sound-on video but PiP didn't start: pause it.
    static let modulaPauseBackgroundVideo = Notification.Name("modula.video.pauseBackground")
}

/// Picture in Picture for the bare AVPlayerLayer surfaces (feed, reels, dock). The full-screen
/// viewer uses AVKit's `VideoPlayer`, which brings its own PiP button once the session is `.playback`.
/// Needs only the `audio` background mode, already in Info.plist; no entitlement.
@MainActor @Observable
final class ModulaPiP: NSObject {
    static let shared = ModulaPiP()
    static var isSupported: Bool { AVPictureInPictureController.isPictureInPictureSupported() }
    /// Settings key `modula.video.autoPiP` (default on): leaving the app during sound-on playback starts PiP.
    static var autoStartEnabled: Bool {
        UserDefaults.standard.object(forKey: "modula.video.autoPiP") as? Bool ?? true
    }

    private(set) var activePlayer: AVPlayer?
    @ObservationIgnored private var controllers: [ObjectIdentifier: AVPictureInPictureController] = [:]
    /// Governed players and who they belong to, weakly: a player can
    /// outlive its controller in PiP, and an account change must still
    /// be able to stop it and drop its buffered frames.
    @ObservationIgnored private var playbackIdentities:
        [ObjectIdentifier: (identity: AuthenticatedMediaPlaybackIdentity, box: WeakPlayer)] = [:]

    private final class WeakPlayer {
        weak var player: AVPlayer?
        init(_ player: AVPlayer) { self.player = player }
    }
    @ObservationIgnored private var retainedView: UIView?
    @ObservationIgnored private var recycleOnStop: AVPlayer?
    @ObservationIgnored private var backgroundToken: NSObjectProtocol?

    private override init() {
        super.init()
        backgroundToken = NotificationCenter.default.addObserver(
            forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main
        ) { _ in
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(1_200))
                guard UIApplication.shared.applicationState == .background, ModulaPiP.shared.activePlayer == nil else { return }
                NotificationCenter.default.post(name: .modulaPauseBackgroundVideo, object: nil)
            }
        }
    }

    func isActive(_ player: AVPlayer?) -> Bool {
        guard let player, let activePlayer else { return false }
        return player === activePlayer
    }

    /// Don't pause on resign-active: PiP is showing, or iOS is about to start it automatically.
    func keepsAlive(_ player: AVPlayer?) -> Bool {
        guard let player else { return false }
        if isActive(player) { return true }
        return Self.isSupported && Self.autoStartEnabled && !player.isMuted && player.rate > 0
            && controllers[ObjectIdentifier(player)]?.canStartPictureInPictureAutomaticallyFromInline == true
    }

    func register(_ pip: AVPictureInPictureController, for player: AVPlayer) {
        controllers[ObjectIdentifier(player)] = pip
    }

    func unregister(for player: AVPlayer, pip: AVPictureInPictureController?) {
        let key = ObjectIdentifier(player)
        if let pip, controllers[key] !== pip { return }
        controllers[key] = nil
    }

    func bind(_ player: AVPlayer, to identity: AuthenticatedMediaPlaybackIdentity) {
        playbackIdentities[ObjectIdentifier(player)] = (identity, WeakPlayer(player))
    }

    func unbind(_ player: AVPlayer) {
        playbackIdentities[ObjectIdentifier(player)] = nil
    }

    /// Every governed player whose account and epoch are no longer
    /// current stops here — PiP closed, item dropped, buffered frames
    /// gone — rather than playing a private video into the next
    /// account. The shared account-change reset calls this with no
    /// current binding, because a departing account has none; URL
    /// playback carries no identity and is untouched.
    func resetForAccountChange(current: GreenfieldClient.AccountBinding? = nil) {
        let stale = playbackIdentities.filter {
            AuthenticatedMediaPlaybackIdentity.shouldClose($0.value.identity, current: current)
        }
        for (key, entry) in stale {
            controllers[key]?.stopPictureInPicture()
            entry.box.player?.pause()
            entry.box.player?.replaceCurrentItem(with: nil)
            if let activePlayer, ObjectIdentifier(activePlayer) == key {
                self.activePlayer = nil
            }
            playbackIdentities[key] = nil
        }
    }

    func start(_ player: AVPlayer?) {
        guard let player, let pip = controllers[ObjectIdentifier(player)] else {
            ModulaToastCenter.shared.show("Picture in Picture isn't available for this video yet.", symbol: "pip")
            return
        }
        Self.activatePlaybackSession(mixing: player.isMuted)
        // A paused video stays paused: starting PiP used to unpause it, and
        // a PiP that never became possible failed in silence.
        if pip.isPictureInPicturePossible {
            pip.startPictureInPicture()
        } else {
            // Possible flips true a moment after the session/layer become ready.
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(350))
                if pip.isPictureInPicturePossible {
                    pip.startPictureInPicture()
                } else {
                    ModulaToastCenter.shared.show("Picture in Picture isn't available for this video yet.", symbol: "pip")
                }
            }
        }
    }

    func stop() {
        guard let activePlayer, let pip = controllers[ObjectIdentifier(activePlayer)] else { return }
        pip.stopPictureInPicture()
    }

    func retainUntilStopped(_ view: UIView) { retainedView = view }
    func recycleWhenStopped(_ player: AVPlayer) { recycleOnStop = player }

    /// `.playback` so sound plays with the silent switch on and PiP can start. Never replaces a
    /// call's `.playAndRecord` session.
    static func activatePlaybackSession(mixing: Bool) {
        let session = AVAudioSession.sharedInstance()
        guard session.category != .playAndRecord else { return }
        let options: AVAudioSession.CategoryOptions = mixing ? [.mixWithOthers] : []
        if session.category != .playback || session.categoryOptions != options {
            try? session.setCategory(.playback, mode: .moviePlayback, options: options)
        }
        try? session.setActive(true)
    }

    fileprivate func didStart(_ pip: AVPictureInPictureController) {
        activePlayer = pip.playerLayer.player
        ModulaSignpost.event("PiPStart")
    }

    fileprivate func didStop(_ pip: AVPictureInPictureController) {
        let player = pip.playerLayer.player
        activePlayer = nil
        if let view = retainedView as? ModulaPlayerLayerView.PlayerLayerUIView, view.window == nil {
            view.detach()
        }
        retainedView = nil
        if let recycle = recycleOnStop, recycle === player {
            // No controller holds it now, so its governed identity goes
            // with the item — a recycled player is nobody's.
            unbind(recycle)
            ModulaPlayerPool.shared.recycle(recycle)
        }
        recycleOnStop = nil
        ModulaSignpost.event("PiPStop")
    }
}

extension ModulaPiP: @preconcurrency AVPictureInPictureControllerDelegate {
    func pictureInPictureControllerDidStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        didStart(pictureInPictureController)
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        didStop(pictureInPictureController)
    }

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error) {
        didStop(pictureInPictureController)
    }

    func pictureInPictureController(
        _ pictureInPictureController: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        completionHandler(true)
    }
}

// MARK: - Video dock (persistent mini player)

/// One mini player above every screen (hosted in RootView). Docking hands the source's URL and
/// position to the dock's own controller (players come from ModulaPlayerPool), so the source cell
/// can scroll away or be released while the dock keeps playing.
@MainActor @Observable
final class ModulaVideoDock {
    static let shared = ModulaVideoDock()

    struct Item: Equatable {
        let id = UUID()
        var url: URL
        var title: String
        /// width / height
        var aspect: CGFloat
        var route: AppRoute?
    }

    enum Corner: String, CaseIterable { case topLeading, topTrailing, bottomLeading, bottomTrailing }

    private(set) var item: Item?
    var corner: Corner = Corner(rawValue: UserDefaults.standard.string(forKey: "video.dock.corner") ?? "") ?? .bottomTrailing {
        didSet { UserDefaults.standard.set(corner.rawValue, forKey: "video.dock.corner") }
    }
    var expanded = false
    let controller = ModulaVideoPlaybackController()

    private init() {}

    /// True only when the dock really took the video, so a viewer never
    /// closes itself onto a mini player that does not exist.
    @discardableResult
    func dock(from source: ModulaVideoPlaybackController, title: String, aspect: CGFloat, route: AppRoute? = nil) -> Bool {
        guard let url = source.currentURL else { return false }
        let seconds = source.currentSeconds
        source.pause()
        // A source-backed video (governed record media) docks through its
        // own authenticated source; the item's URL stays an identity only
        // and is never loaded bare.
        if let identity = source.itemPlaybackIdentity, let rebuild = source.itemRebuild {
            controller.attach(item: rebuild(), identity: identity, rebuild: rebuild)
        } else {
            controller.attach(url: url)
        }
        controller.start(at: seconds)
        item = Item(url: url, title: title, aspect: min(max(aspect, 0.5), 2.0), route: route)
        expanded = false
        HapticEngine.shared.play(.selection)
        ModulaSignpost.event("DockOpen")
        return true
    }

    func close() {
        if ModulaPiP.shared.isActive(controller.player) { ModulaPiP.shared.stop() }
        controller.release()
        item = nil
        expanded = false
        ModulaSignpost.event("DockClose")
    }

    /// A docked governed video — its title and frames included — belongs
    /// to the account and epoch that docked it. When they are no longer
    /// current the dock closes; a URL video is not this contract's.
    func resetForAccountChange(current: GreenfieldClient.AccountBinding? = nil) {
        guard AuthenticatedMediaPlaybackIdentity.shouldClose(
            controller.itemPlaybackIdentity, current: current
        ) else { return }
        close()
    }
}

struct ModulaVideoDockHost: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.shellChromeMetrics) private var chromeMetrics
    @State private var drag: CGSize = .zero
    @State private var dismissing = false
    /// Dock → expanded: the cover zooms out of the tile (kept mounted, invisible, while expanded).
    @Namespace private var dockZoom
    private var dock: ModulaVideoDock { ModulaVideoDock.shared }

    var body: some View {
        GeometryReader { geometry in
            if let item = dock.item, let player = dock.controller.player {
                let size = tileSize(item)
                let origin = position(for: dock.corner, size: size, in: geometry)
                tile(item: item, player: player)
                    .modulaZoomSource(id: "dock", namespace: dockZoom)
                    .frame(width: size.width, height: size.height)
                    .position(x: origin.x + drag.width, y: origin.y + drag.height)
                    .opacity(dismissing || dock.expanded ? 0 : 1)
                    .allowsHitTesting(!dock.expanded)
                    .gesture(
                        DragGesture(minimumDistance: 6)
                            .onChanged { drag = $0.translation }
                            .onEnded { value in finishDrag(value, size: size, origin: origin, in: geometry) }
                    )
                    .transition(reduceMotion ? .opacity : .scale(scale: 0.6).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.82), value: dock.item)
        .fullScreenCover(isPresented: Binding(get: { dock.expanded }, set: { dock.expanded = $0 })) {
            ModulaVideoDockExpanded()
                .modulaZoomDestination(id: "dock", namespace: dockZoom, reduceMotion: ModulaEffectGate.reduceMotion(reduceMotion))
        }
    }

    private func tileSize(_ item: ModulaVideoDock.Item) -> CGSize {
        // Landscape: 176 wide. Portrait (reels): 200 tall.
        item.aspect >= 1
            ? CGSize(width: 176, height: 176 / item.aspect)
            : CGSize(width: 200 * item.aspect, height: 200)
    }

    private func position(for corner: ModulaVideoDock.Corner, size: CGSize, in geometry: GeometryProxy) -> CGPoint {
        let inset = geometry.safeAreaInsets
        let margin: CGFloat = 12
        let left = inset.leading + margin + size.width / 2
        let right = geometry.size.width - inset.trailing - margin - size.width / 2
        let top = inset.top + 56 + size.height / 2
        // Clear whatever chrome the shell actually drew (find 40: the
        // media tile exists only for real playback, and it floats above
        // the bar, never on it) -- tab capsule, accessory bar and the
        // acting-as pill. The old magic 76 predated the accessory bar and
        // subtracted a bottom inset this geometry already excludes, so the
        // tile could land on the capsules. RootView injects the metrics
        // around this overlay; on the shell alone they read zero here.
        let bottom = geometry.size.height - chromeMetrics.reservedBottomHeight - margin - size.height / 2
        switch corner {
        case .topLeading: return CGPoint(x: left, y: top)
        case .topTrailing: return CGPoint(x: right, y: top)
        case .bottomLeading: return CGPoint(x: left, y: bottom)
        case .bottomTrailing: return CGPoint(x: right, y: bottom)
        }
    }

    private func finishDrag(_ value: DragGesture.Value, size: CGSize, origin: CGPoint, in geometry: GeometryProxy) {
        let projected = CGPoint(x: origin.x + value.predictedEndTranslation.width, y: origin.y + value.predictedEndTranslation.height)
        let spring: Animation? = reduceMotion ? nil : .spring(response: 0.34, dampingFraction: 0.8)
        // Flung past a side edge: swipe away.
        if projected.x < -size.width * 0.1 || projected.x > geometry.size.width + size.width * 0.1 {
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                drag.width = projected.x < 0 ? -geometry.size.width : geometry.size.width
                dismissing = true
            }
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(reduceMotion ? 0 : 200))
                dock.close()
                drag = .zero
                dismissing = false
            }
            HapticEngine.shared.play(.selection)
            return
        }
        let current = CGPoint(x: origin.x + value.translation.width + value.predictedEndTranslation.width * 0.25,
                              y: origin.y + value.translation.height + value.predictedEndTranslation.height * 0.25)
        let nearest = ModulaVideoDock.Corner.allCases.min { a, b in
            distance(position(for: a, size: size, in: geometry), current) < distance(position(for: b, size: size, in: geometry), current)
        } ?? .bottomTrailing
        withAnimation(spring) {
            dock.corner = nearest
            drag = .zero
        }
        HapticEngine.shared.play(.selection)
    }

    private func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { hypot(a.x - b.x, a.y - b.y) }

    private func tile(item: ModulaVideoDock.Item, player: AVPlayer) -> some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        return ZStack {
            Color.black
            ModulaPlayerLayerView(player: player, gravity: .resizeAspectFill,
                                  autoPiP: !dock.controller.isMuted && dock.controller.wantsPlayback)
                .allowsHitTesting(false)
            VStack {
                HStack {
                    Spacer()
                    Button { dock.close() } label: {
                        Image(systemName: "xmark").font(.caption.bold()).frame(width: 28, height: 28)
                    }
                    .buttonStyle(.plain)
                    .modulaGlass(in: Circle(), tint: .black.opacity(0.3))
                    .accessibilityLabel("Close mini player")
                }
                Spacer()
                HStack {
                    Button { dock.controller.toggle() } label: {
                        Image(systemName: dock.controller.wantsPlayback ? "pause.fill" : "play.fill")
                            .font(.caption.bold()).frame(width: 28, height: 28)
                    }
                    .buttonStyle(.plain)
                    .modulaGlass(in: Circle(), tint: .black.opacity(0.3))
                    .accessibilityLabel(dock.controller.wantsPlayback ? "Pause" : "Play")
                    Spacer()
                    Button { dock.controller.toggleMute() } label: {
                        Image(systemName: dock.controller.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                            .font(.caption.bold()).frame(width: 28, height: 28)
                    }
                    .buttonStyle(.plain)
                    .modulaGlass(in: Circle(), tint: .black.opacity(0.3))
                    .accessibilityLabel(dock.controller.isMuted ? "Unmute" : "Mute")
                }
            }
            .foregroundStyle(.white)
            .padding(6)
            VStack {
                Spacer()
                GeometryReader { bar in
                    Capsule().fill(.white).frame(width: bar.size.width * dock.controller.progress, height: 2)
                }
                .frame(height: 2)
            }
            .allowsHitTesting(false)
        }
        .clipShape(shape)
        .padding(3)
        .modulaGlass(in: shape, specular: true)
        .shadow(color: .black.opacity(0.28), radius: 14, y: 6)
        .contentShape(shape)
        .onTapGesture {
            HapticEngine.shared.play(.navigation)
            dock.expanded = true
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Mini player, \(item.title)")
        .accessibilityHint("Double tap to expand. Swipe off the side to close.")
        .accessibilityAction(named: "Close") { dock.close() }
        .accessibilityIdentifier("video.dock")
    }
}

/// Tap-to-expand view for the dock's player. Pull down or "Minimise" to return to the dock.
struct ModulaVideoDockExpanded: View {
    @Environment(AppEnvironment.self) private var app
    private var dock: ModulaVideoDock { ModulaVideoDock.shared }
    @State private var scrubbing: Double?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let player = dock.controller.player {
                ModulaPlayerLayerView(player: player, autoPiP: !dock.controller.isMuted && dock.controller.wantsPlayback)
                    .ignoresSafeArea()
                    .onTapGesture { dock.controller.toggle() }
            }
            VStack(spacing: 14) {
                HStack(spacing: 12) {
                    ModulaGlassIconButton(title: "Minimise", systemImage: "chevron.down", foreground: .white) {
                        dock.expanded = false
                    }
                    Text(dock.item?.title ?? "Video")
                        .font(.subheadline.weight(.semibold)).lineLimit(1)
                    Spacer()
                    if ModulaPiP.isSupported {
                        ModulaGlassIconButton(title: "Picture in Picture", systemImage: "pip.enter", foreground: .white) {
                            ModulaPiP.shared.start(dock.controller.player)
                        }
                    }
                    ModulaCloseButton(foreground: .white) {
                        dock.close()
                    }
                }
                Spacer()
                if let route = dock.item?.route {
                    Button("Open", systemImage: "arrow.up.forward") {
                        dock.expanded = false
                        app.navigation.push(route)
                    }
                    .buttonStyle(.modulaSecondary)
                }
                HStack(spacing: 12) {
                    Button { dock.controller.toggle() } label: {
                        Image(systemName: dock.controller.wantsPlayback ? "pause.fill" : "play.fill").frame(width: 36, height: 36)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(dock.controller.wantsPlayback ? "Pause" : "Play")
                    Slider(value: Binding(
                        get: { scrubbing ?? dock.controller.progress },
                        set: { scrubbing = $0; dock.controller.scrub(to: $0) }
                    ), in: 0...1) { editing in
                        if !editing, let value = scrubbing { dock.controller.seek(to: value); scrubbing = nil }
                    }
                    .tint(.white)
                    .accessibilityLabel("Video position")
                    Button { dock.controller.toggleMute() } label: {
                        Image(systemName: dock.controller.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill").frame(width: 36, height: 36)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(dock.controller.isMuted ? "Unmute" : "Mute")
                }
                .padding(.horizontal, 14).padding(.vertical, 6)
                .modulaGlass(in: Capsule(), tint: .black.opacity(0.25))
            }
            .foregroundStyle(.white)
            .padding(16)
        }
        .modulaPullDownToDismiss { dock.expanded = false }
        .statusBarHidden()
    }
}



// MARK: - Audio dock (find 446, the real in-app form)

/// Find 446: an island that expands continuously into the full player.
/// The system Dynamic Island cannot do that -- ActivityKit draws bounded
/// compact, minimal and expanded regions in the extension, and a tap
/// opens the app; there is no API that morphs the system island into an
/// in-app player, and Modula's one Live Activity is the Board Focus
/// timer. So this is the honest form: one in-app playback object for a
/// real channel voice note, compact above the shell chrome and expanding
/// in place into its full controls, with the same AVPlayer throughout,
/// so playback never restarts or hands over.
///
/// What it deliberately is not: live audio (audio rooms have no media
/// client in this build), a call surface, or a music player. A channel
/// voice note carries no artwork and no waveform samples on the wire
/// ({kind, url, mimeType, durationSeconds}), so none is drawn -- the
/// progress, times and transport are the player's own, and a failed
/// item says so instead of counting up over silence.
enum ModulaAudioDockLogic {
    static func progress(elapsed: TimeInterval, duration: TimeInterval) -> Double {
        guard duration > 0, duration.isFinite else { return 0 }
        return min(max(elapsed / duration, 0), 1)
    }

    static func seekSeconds(fraction: Double, duration: TimeInterval) -> TimeInterval {
        guard duration > 0, duration.isFinite else { return 0 }
        return min(max(fraction, 0), 1) * duration
    }

    static func skipped(elapsed: TimeInterval, by seconds: TimeInterval,
                        duration: TimeInterval) -> TimeInterval {
        let target = elapsed + seconds
        guard duration > 0, duration.isFinite else { return max(0, target) }
        return min(max(target, 0), duration)
    }

    static func clock(_ interval: TimeInterval) -> String {
        let total = max(0, Int(interval.rounded()))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

@MainActor @Observable
final class ModulaAudioDock {
    static let shared = ModulaAudioDock()

    struct Item: Equatable {
        let url: URL
        let title: String
        let subtitle: String
    }

    private(set) var item: Item?
    private(set) var isPlaying = false
    private(set) var elapsed: TimeInterval = 0
    private(set) var duration: TimeInterval = 0
    private(set) var failed = false
    var expanded = false

    @ObservationIgnored private var player: AVPlayer?
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var endObserver: NSObjectProtocol?
    @ObservationIgnored private var failureObserver: NSObjectProtocol?
    @ObservationIgnored private var statusObservation: NSKeyValueObservation?
    @ObservationIgnored private var identityKey: String?
    /// Bumped on every play and close, as the video controller's
    /// attach generation: a queued callback from a replaced or closed
    /// note can never write the current note's state.
    @ObservationIgnored private var playbackGeneration = 0

    private init() {}

    /// Starts (or replaces) the docked note at the position the inline
    /// row had really reached. No identity, no dock: a note must never
    /// keep playing into the next account or acting identity.
    @discardableResult
    func play(url: URL, title: String, subtitle: String, durationHint: TimeInterval?,
              startAt: TimeInterval, identityKey: String?) -> Bool {
        guard let identityKey, !identityKey.isEmpty else { return false }
        close()
        playbackGeneration += 1
        let generation = playbackGeneration
        self.identityKey = identityKey
        item = Item(url: url, title: title, subtitle: subtitle)
        duration = max(0, durationHint ?? 0)
        elapsed = ModulaAudioDockLogic.skipped(elapsed: startAt, by: 0, duration: duration)
        failed = false
        expanded = false
        let player = AVPlayer(url: url)
        self.player = player
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.25, preferredTimescale: 600), queue: .main) { [weak self] time in
            Task { @MainActor in
                guard let self, generation == self.playbackGeneration,
                      let current = self.player?.currentItem else { return }
                if current.status == .failed {
                    self.markFailed(generation: generation)
                    return
                }
                let real = current.duration.seconds
                if real.isFinite, real > 0 { self.duration = real }
                if time.seconds.isFinite { self.elapsed = max(0, time.seconds) }
            }
        }
        // Failure is not left to the periodic tick: an item that fails
        // before time advances may never tick again, so the plain
        // failure line would never arrive. The item's own status and
        // its failure to reach the end are observed directly, the same
        // signals the video controller listens to.
        if let playerItem = player.currentItem {
            statusObservation = playerItem.observe(\.status, options: [.initial, .new]) { [weak self] _, _ in
                Task { @MainActor in self?.itemStatusChanged(generation: generation) }
            }
            failureObserver = NotificationCenter.default.addObserver(
                forName: AVPlayerItem.failedToPlayToEndTimeNotification,
                object: playerItem, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.markFailed(generation: generation) }
            }
        }
        endObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification,
            object: player.currentItem, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, generation == self.playbackGeneration else { return }
                self.isPlaying = false
                if self.duration > 0 { self.elapsed = self.duration }
            }
        }
        if elapsed > 0 { player.seek(to: CMTime(seconds: elapsed, preferredTimescale: 600)) }
        resume()
        return true
    }

    private func itemStatusChanged(generation: Int) {
        guard generation == playbackGeneration, let current = player?.currentItem else { return }
        if current.status == .failed {
            markFailed(generation: generation)
            return
        }
        let real = current.duration.seconds
        if real.isFinite, real > 0 { duration = real }
    }

    private func markFailed(generation: Int) {
        guard generation == playbackGeneration, player != nil else { return }
        failed = true
        isPlaying = false
        player?.pause()
    }

    func toggle() {
        guard player != nil, !failed else { return }
        if isPlaying {
            player?.pause()
            isPlaying = false
        } else {
            // A finished note plays again from the start, not from its end.
            if duration > 0, elapsed >= duration { seek(to: 0) }
            resume()
        }
    }

    private func resume() {
        guard let player else { return }
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .spokenAudio, options: [])
        try? session.setActive(true)
        // Settings, Audio, Voice playback speed, as every voice player.
        player.defaultRate = ModulaPreferences.voicePlaybackSpeed
        player.play()
        player.rate = ModulaPreferences.voicePlaybackSpeed
        isPlaying = true
    }

    func seek(to seconds: TimeInterval) {
        let target = ModulaAudioDockLogic.skipped(elapsed: seconds, by: 0, duration: duration)
        elapsed = target
        player?.seek(to: CMTime(seconds: target, preferredTimescale: 600))
    }

    func skip(by seconds: TimeInterval) {
        seek(to: ModulaAudioDockLogic.skipped(elapsed: elapsed, by: seconds, duration: duration))
    }

    /// The host calls this whenever the account or acting identity moves,
    /// including when it is first built after a switch.
    func identityChanged(to key: String?) {
        if item != nil, key != identityKey { close() }
    }

    func close() {
        playbackGeneration += 1
        if let timeObserver, let player { player.removeTimeObserver(timeObserver) }
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        if let failureObserver { NotificationCenter.default.removeObserver(failureObserver) }
        statusObservation?.invalidate()
        timeObserver = nil
        endObserver = nil
        failureObserver = nil
        statusObservation = nil
        player?.pause()
        player = nil
        item = nil
        identityKey = nil
        isPlaying = false
        elapsed = 0
        duration = 0
        failed = false
        expanded = false
    }
}

/// Compact above the shell chrome; tapping the note expands the same
/// card in place into the full controls, and Minimise collapses it back.
/// One view, one player: nothing is presented, so nothing can restart.
struct ModulaAudioDockHost: View {
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.shellChromeMetrics) private var chromeMetrics
    @State private var scrubbing: Double?
    private var dock: ModulaAudioDock { ModulaAudioDock.shared }

    private var identityKey: String? {
        ModulaRecordingIdentity.key(accountId: app.auth.account?.accountId,
                                    actingActorId: app.actingActor.actingActorId)
    }

    var body: some View {
        Group {
            if let item = dock.item {
                card(item)
                    .padding(.horizontal, ModulaSpacing.md)
                    .padding(.bottom, chromeMetrics.reservedBottomHeight + ModulaSpacing.xs)
            }
        }
        .onChange(of: identityKey, initial: true) { _, key in dock.identityChanged(to: key) }
    }

    private func card(_ item: ModulaAudioDock.Item) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Button { dock.toggle() } label: {
                    Image(systemName: dock.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 34))
                        .frame(width: ModulaLayout.minimumTouch, height: ModulaLayout.minimumTouch)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(dock.failed)
                .accessibilityLabel(dock.isPlaying ? "Pause voice note" : "Play voice note")
                Button {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.85)) {
                        dock.expanded.toggle()
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text(dock.failed ? "This voice note could not be played." : item.subtitle)
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(item.title), \(item.subtitle)")
                .accessibilityHint(dock.expanded ? "Double tap to minimise the player" : "Double tap to expand the player")
                Text("\(ModulaAudioDockLogic.clock(dock.elapsed)) / \(ModulaAudioDockLogic.clock(dock.duration))")
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    .accessibilityHidden(true)
                Button { dock.close() } label: {
                    Image(systemName: "xmark").font(.caption.bold())
                        .frame(width: ModulaLayout.minimumTouch, height: ModulaLayout.minimumTouch)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close player")
            }
            if dock.expanded, !dock.failed {
                Slider(value: Binding(
                    get: { scrubbing ?? ModulaAudioDockLogic.progress(elapsed: dock.elapsed, duration: dock.duration) },
                    set: { scrubbing = $0 }
                ), in: 0...1) { editing in
                    if !editing, let value = scrubbing {
                        dock.seek(to: ModulaAudioDockLogic.seekSeconds(fraction: value, duration: dock.duration))
                        scrubbing = nil
                    }
                }
                .disabled(dock.duration <= 0)
                .accessibilityLabel("Voice note position")
                .accessibilityValue("\(ModulaAudioDockLogic.clock(dock.elapsed)) of \(ModulaAudioDockLogic.clock(dock.duration))")
                HStack(spacing: 16) {
                    transport("gobackward.15", label: "Back 15 seconds") { dock.skip(by: -15) }
                    transport(dock.isPlaying ? "pause.fill" : "play.fill",
                              label: dock.isPlaying ? "Pause" : "Play") { dock.toggle() }
                    transport("goforward.15", label: "Forward 15 seconds") { dock.skip(by: 15) }
                    Spacer(minLength: 0)
                    Button("Minimise") {
                        withAnimation(reduceMotion ? nil : .spring(response: 0.36, dampingFraction: 0.85)) {
                            dock.expanded = false
                        }
                    }
                    .font(.subheadline.weight(.semibold))
                    .frame(minHeight: ModulaLayout.minimumTouch)
                }
            } else if !dock.failed {
                ProgressView(value: ModulaAudioDockLogic.progress(elapsed: dock.elapsed, duration: dock.duration))
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(maxWidth: 560)
        .modulaGlass(in: RoundedRectangle(cornerRadius: ModulaRadius.panel, style: .continuous), interactive: false)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("audio.dock")
    }

    private func transport(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 20, weight: .semibold))
                .frame(width: ModulaLayout.minimumTouch, height: ModulaLayout.minimumTouch)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }
}

/// Last playback position for long videos opened full screen (≥ 60 s; kept between 10 s and the
/// last 10 s). Local only.
enum ModulaPlaybackPositions {
    private static let key = "video.positions.v1"
    private static let maxEntries = 40

    static func position(for url: URL) -> Double? {
        let all = UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]
        return all[url.absoluteString]
    }

    static func record(_ seconds: Double, duration: Double, for url: URL) {
        var all = UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]
        let id = url.absoluteString
        if duration >= 60, seconds >= 10, seconds < duration - 10 {
            all[id] = seconds
            if all.count > maxEntries, let drop = all.keys.first(where: { $0 != id }) { all[drop] = nil }
        } else {
            all[id] = nil
        }
        UserDefaults.standard.set(all, forKey: key)
    }

    /// Governed record media, `progress: "device"`: keyed by the asset id
    /// the server supplied, scoped to the account that could read it, so a
    /// second account on this device inherits no position — and no URL,
    /// custom-scheme or otherwise, is ever the key.
    static func position(forAssetId assetId: String, accountID: String) -> Double? {
        let all = UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]
        return all["asset:\(accountID):\(assetId)"]
    }

    static func record(_ seconds: Double, duration: Double, forAssetId assetId: String, accountID: String) {
        var all = UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]
        let id = "asset:\(accountID):\(assetId)"
        if seconds >= 5, duration <= 0 || seconds < duration - 5 {
            all[id] = seconds
            if all.count > maxEntries, let drop = all.keys.first(where: { $0 != id }) { all[drop] = nil }
        } else {
            all[id] = nil
        }
        UserDefaults.standard.set(all, forKey: key)
    }

    static func clock(_ seconds: Double) -> String {
        // One clock everywhere, hours included: 3661 seconds is 1:01:01,
        // never 61:01.
        ModulaVideoPlayerLogic.clock(seconds)
    }
}
