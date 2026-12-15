import AVFoundation
import SwiftUI
import UIKit

// Round 12 video: remembered speed and captions, a scrubbable progress bar with a time bubble,
// smoother feed autoplay hand-off, and releasing off-screen feed players (memory) without losing
// your place.

// MARK: - Remembered preferences

/// Feed video speed, remembered across videos and launches (Reels keep their own).
enum ModulaVideoRateMemory {
    static let key = "modula.video.rate"
    static let rates: [Float] = [0.5, 1, 1.25, 1.5, 2]

    nonisolated static var saved: Float {
        let value = UserDefaults.standard.float(forKey: key)
        return rates.contains(value) ? value : 1
    }

    nonisolated static func save(_ rate: Float) {
        UserDefaults.standard.set(rates.contains(rate) ? rate : 1, forKey: key)
    }

    nonisolated static func label(_ rate: Float) -> String {
        abs(rate - 1) < 0.01 ? "Normal" : String(format: "%g×", Double(rate))
    }
}

/// Captions on/off as an explicit choice. Until you choose, the system's Accessibility › Subtitles
/// & Captioning setting applies (AVPlayer's automatic media selection).
enum ModulaVideoCaptions {
    static let key = "modula.video.captions"
    nonisolated static var choice: Bool? { UserDefaults.standard.object(forKey: key) as? Bool }
    nonisolated static func set(_ on: Bool) { UserDefaults.standard.set(on, forKey: key) }
    /// What the toggle should read before an explicit choice: the system
    /// Closed Captions setting AVPlayer is already following, not a
    /// guessed "off".
    @MainActor static var effective: Bool { choice ?? UIAccessibility.isClosedCaptioningEnabled }
}

/// Find 418: quality is only a real choice on an adaptive stream.
/// `preferredPeakBitRate` steers HLS variant selection; on the single
/// progressive file Modula posts carry today it changes nothing, so no
/// quality picker is drawn there -- a picker that cannot change the
/// bytes would be fake. Renditions need a server transcode pipeline.
enum ModulaVideoStreamLogic {
    nonisolated static func isAdaptiveStream(_ url: URL?) -> Bool {
        guard let url, !url.isFileURL else { return false }
        return url.pathExtension.lowercased() == "m3u8"
    }

    /// The captions control exists only once a legible track is known to
    /// exist. Unknown is not "probably": the toggle used to show while
    /// `hasCaptions` was still nil, on videos with no captions at all.
    nonisolated static func showsCaptionsControl(hasCaptions: Bool?) -> Bool { hasCaptions == true }
}

extension ModulaVideoPlaybackController {
    /// Applies remembered speed (feed only) and captions once per attached video.
    func applyRememberedPreferencesIfNeeded() {
        guard !preferencesApplied, player != nil else { return }
        preferencesApplied = true
        if remembersRate { setRate(ModulaVideoRateMemory.saved) }
        if let on = ModulaVideoCaptions.choice {
            applyCaptions(on, announce: false)
        } else {
            // Find 418: probe without choosing, so the menu knows whether
            // a legible track exists at all. Selection stays the system's
            // until the person picks.
            probeCaptions()
        }
    }

    private func probeCaptions() {
        guard let item = player?.currentItem else { return }
        Task { @MainActor [weak self] in
            let group = try? await item.asset.loadMediaSelectionGroup(for: .legible)
            // A recycled controller may hold another video by now.
            guard let self, self.player?.currentItem === item else { return }
            self.hasCaptions = !(group?.options.isEmpty ?? true)
        }
    }

    func setRememberedRate(_ rate: Float) {
        setRate(rate)
        ModulaVideoRateMemory.save(rate)
    }

    func setCaptions(_ on: Bool) {
        ModulaVideoCaptions.set(on)
        applyCaptions(on, announce: true)
    }

    /// Selects the best legible track for your languages (or none). Videos without captions are
    /// left alone; returns through `hasCaptions` so the menu can say so.
    private func applyCaptions(_ on: Bool, announce: Bool) {
        guard let item = player?.currentItem else { return }
        Task { @MainActor [weak self] in
            let loaded = try? await item.asset.loadMediaSelectionGroup(for: .legible)
            guard self?.player?.currentItem === item else { return }
            guard let group = loaded, !group.options.isEmpty else {
                self?.hasCaptions = false
                if announce, on { ModulaToastCenter.shared.show("This video has no captions", symbol: "captions.bubble") }
                return
            }
            self?.hasCaptions = true
            if on {
                let preferred = AVMediaSelectionGroup.mediaSelectionOptions(from: group.options,
                                                                            filteredAndSortedAccordingToPreferredLanguages: Locale.preferredLanguages)
                item.select(preferred.first ?? group.options.first, in: group)
            } else if group.allowsEmptySelection {
                item.select(nil, in: group)
            }
        }
    }

    /// Seek without changing play/pause (resume after a released feed player comes back).
    func seek(seconds: Double) {
        guard let player, seconds > 0.5 else { return }
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .positiveInfinity)
    }
}

// MARK: - Off-screen release (memory)

/// Where a released feed video was, so scrolling back continues instead of restarting.
/// In memory only, last 40 videos.
@MainActor
enum ModulaFeedVideoResume {
    private static var positions: [URL: Double] = [:]
    private static var order: [URL] = []
    static let capacity = 40

    static func remember(_ seconds: Double, duration: Double, for url: URL) {
        // Not worth resuming the first second, or the last two (it finished).
        guard seconds > 1, duration <= 0 || seconds < duration - 2 else { forget(url); return }
        if positions[url] == nil { order.append(url) }
        positions[url] = seconds
        while order.count > capacity { positions[order.removeFirst()] = nil }
    }

    static func take(_ url: URL) -> Double? {
        guard let value = positions[url] else { return nil }
        forget(url)
        return value
    }

    static func forget(_ url: URL) {
        positions[url] = nil
        order.removeAll { $0 == url }
    }

    static func reset() { positions.removeAll(); order.removeAll() }
}

// MARK: - Autoplay hand-off

enum FeedVideoHandoff {
    /// Which video should play. The playing one keeps going while it's still mostly visible
    /// (down to `threshold - hysteresis`) unless another is clearly more visible (`margin`), so two
    /// half-visible videos no longer flip-flop on every scroll tick.
    nonisolated static func pick<ID: Hashable>(visibility: [ID: Double], current: ID?, threshold: Double,
                                              hysteresis: Double = 0.1, margin: Double = 0.2) -> ID? {
        let best = visibility.filter { $0.value >= threshold }.max { lhs, rhs in lhs.value < rhs.value }
        guard let current, let currentValue = visibility[current], currentValue >= threshold - hysteresis else {
            return best?.key
        }
        guard let best, best.key != current else { return current }
        return best.value >= currentValue + margin ? best.key : current
    }
}

// MARK: - Scrub bar

/// Feed video progress you can drag: the frame under your finger shows (live scrub), a time
/// bubble follows the finger, and it lands precisely on release. VoiceOver: swipe up/down to skip.
struct ModulaVideoScrubBar: View {
    let controller: ModulaVideoPlaybackController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dragging: Double?

    var body: some View {
        GeometryReader { proxy in
            let width = max(proxy.size.width, 1)
            let played = dragging ?? controller.progress
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.25))
                Capsule().fill(.white.opacity(0.4)).frame(width: width * controller.buffered)
                Capsule().fill(.white).frame(width: width * played)
                if dragging != nil {
                    Circle().fill(.white).frame(width: 12, height: 12)
                        .offset(x: min(max(width * played - 6, 0), width - 12))
                }
            }
            .frame(height: dragging == nil ? 3 : 6)
            .frame(maxHeight: .infinity)
            .overlay(alignment: .topLeading) {
                if let dragging, controller.duration > 0 {
                    Text(ModulaPlaybackPositions.clock(dragging * controller.duration) + " / " + ModulaPlaybackPositions.clock(controller.duration))
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(.black.opacity(0.6), in: Capsule())
                        .fixedSize()
                        .offset(x: min(max(width * dragging - 44, 0), max(width - 88, 0)), y: -26)
                        .transition(.opacity)
                        .allowsHitTesting(false)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                // A short minimum distance and a horizontal check, so a vertical feed scroll that
                // starts on the bar still scrolls instead of scrubbing.
                DragGesture(minimumDistance: 6)
                    .onChanged { value in
                        if dragging == nil, abs(value.translation.height) > abs(value.translation.width) { return }
                        let fraction = min(max(value.location.x / width, 0), 1)
                        dragging = fraction
                        controller.scrub(to: fraction)
                    }
                    .onEnded { value in
                        guard dragging != nil else { return }
                        let fraction = min(max(value.location.x / width, 0), 1)
                        controller.seek(to: fraction)
                        dragging = nil
                        HapticEngine.shared.play(.selection)
                    }
            )
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: dragging == nil)
        }
        .frame(height: 28)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Video progress")
        .accessibilityValue("\(ModulaPlaybackPositions.clock(controller.progress * controller.duration)) of \(ModulaPlaybackPositions.clock(controller.duration))")
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: controller.skip(by: 10)
            case .decrement: controller.skip(by: -10)
            @unknown default: break
            }
        }
    }
}
