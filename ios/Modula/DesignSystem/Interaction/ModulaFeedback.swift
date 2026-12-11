import AVFoundation
import Foundation
import UIKit

// One sound + haptics vocabulary for the whole app (X-UI foundation, 11 Dec 2026).
//
// Seven cues, not eleven: an install, purchase or equip is `unlock` or `complete`
// at the call site until a real surface proves it needs its own sound. A cue fires
// only on an event that actually occurred — never to imply a success, install,
// purchase or unlock the server has not confirmed — and sound is never the only
// feedback: every cue has a haptic and a visible change beside it.
//
// All sound is original procedural synthesis (sine + second harmonic, or a short
// low-passed noise burst for the tick). No bundled audio, no system sound ids.
enum ModulaCue: String, CaseIterable, Sendable {
    case tick, open, close, send, complete, unlock, error

    /// The haptic paired with this cue. Total by construction: a new cue cannot
    /// ship without one.
    var haptic: HapticSemantic {
        switch self {
        case .tick: .selection
        case .open: .contextOpen
        case .close: .lightImpact
        case .send: .confirmation
        case .complete: .success
        case .unlock: .saveComplete
        case .error: .failure
        }
    }

    /// The synthesised tones. Gains stay at or below 0.3 and the whole cue,
    /// tail included, at or below 0.35 s (unit-tested).
    var tones: [ModulaSynthTone] {
        switch self {
        case .tick:
            [ModulaSynthTone(from: 0, to: 0, dur: 0.03, gain: 0.14, noiseBurst: true)]
        case .open:
            [ModulaSynthTone(from: 520, to: 780, dur: 0.09, gain: 0.18)]
        case .close:
            [ModulaSynthTone(from: 720, to: 480, dur: 0.09, gain: 0.16)]
        case .send:
            [ModulaSynthTone(from: 460, to: 920, dur: 0.11, gain: 0.18, noise: 0.12),
             ModulaSynthTone(from: 1240, to: 1240, dur: 0.07, gain: 0.12)]
        case .complete:
            [ModulaSynthTone(from: 660, to: 660, dur: 0.08, gain: 0.18),
             ModulaSynthTone(from: 990, to: 990, dur: 0.14, gain: 0.2)]
        case .unlock:
            [ModulaSynthTone(from: 540, to: 540, dur: 0.07, gain: 0.16),
             ModulaSynthTone(from: 810, to: 810, dur: 0.07, gain: 0.18),
             ModulaSynthTone(from: 1215, to: 1215, dur: 0.15, gain: 0.2)]
        case .error:
            [ModulaSynthTone(from: 220, to: 190, dur: 0.12, gain: 0.2),
             ModulaSynthTone(from: 185, to: 165, dur: 0.16, gain: 0.18)]
        }
    }
}

/// The one interface-sound decision, pure like `HapticGate` so it is unit-tested
/// without audio hardware.
enum ModulaFeedbackGate {
    /// Scrubbing a reel or slider must not machine-gun the tick.
    static let tickMinimumInterval: TimeInterval = 0.04

    static func shouldSound(cue: ModulaCue, enabled: Bool, voiceOver: Bool,
                            secondsSinceLastTick: TimeInterval?) -> Bool {
        guard enabled, !voiceOver else { return false }
        if cue == .tick, let secondsSinceLastTick {
            return secondsSinceLastTick >= tickMinimumInterval
        }
        return true
    }
}

@MainActor
enum ModulaFeedback {
    nonisolated static let interfaceSoundsKey = "modula.feedback.interfaceSounds"

    private static var lastTickAt: Date?

    static var interfaceSoundsEnabled: Bool {
        UserDefaults.standard.object(forKey: interfaceSoundsKey) as? Bool ?? true
    }

    /// Play a cue's sound and, unless told not to, its haptic.
    ///
    /// `haptics: false` exists because most call sites already play a haptic
    /// through `HapticEngine` — adopters must not double-buzz. Haptics always go
    /// through `HapticEngine` / `HapticGate`; there is no second generator path.
    /// Sound may legitimately stay silent (setting off, VoiceOver, silent switch,
    /// a call or playback owning the session), so callers must never treat it as
    /// confirmation that anything happened.
    static func play(_ cue: ModulaCue, haptics: Bool = true) {
        if haptics { HapticEngine.shared.play(cue.haptic) }
        let now = Date()
        let sinceTick = lastTickAt.map { now.timeIntervalSince($0) }
        guard ModulaFeedbackGate.shouldSound(cue: cue, enabled: interfaceSoundsEnabled,
                                             voiceOver: UIAccessibility.isVoiceOverRunning,
                                             secondsSinceLastTick: sinceTick) else { return }
        if cue == .tick { lastTickAt = now }
        ModulaSoundSynthesiser.shared.play(key: "cue.\(cue.rawValue)", tones: cue.tones)
    }
}

// MARK: - Shared synthesiser

/// One tone of a synthesised cue: a sine chirp from `from` to `to` hertz with a
/// second harmonic, or — with `noiseBurst` — a short low-passed noise tick.
struct ModulaSynthTone: Equatable, Sendable {
    var from: Double
    var to: Double
    var dur: Double
    var gain: Double
    var noise: Double = 0
    var noiseBurst: Bool = false
}

/// The design system's one AVAudioEngine synthesiser, extracted from
/// `MascotSound` (which now delegates here, keeping its six cues, its own
/// toggle and identical tones). The Product Hub spine tick stays Hub-owned
/// until the Hub overhaul lands; it can adopt `.tick` after that.
///
/// Behaviour, carried over from the mascot: `.ambient` + `.mixWithOthers` so
/// the silent switch silences it; a session another feature owns (a call,
/// video, voice notes) is refused, never hijacked; simulator no-op; buffers
/// synthesised lazily per cue; the engine pauses after 4 s idle. One addition:
/// `secondaryAudioShouldBeSilencedHint` (a phone call, a recording in another
/// app) also silences cues, so they are call-safe even when Modula's own
/// session is still ambient.
@MainActor
final class ModulaSoundSynthesiser {
    static let shared = ModulaSoundSynthesiser()

    /// Tail added after the last tone so the decay is never clipped.
    nonisolated static let tail: TimeInterval = 0.03

    private var engine: AVAudioEngine?
    private var player: AVAudioPlayerNode?
    private var buffers: [String: AVAudioPCMBuffer] = [:]
    private var idleStop: Task<Void, Never>?
    private let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!

    func play(key: String, tones: [ModulaSynthTone]) {
        #if targetEnvironment(simulator)
        // CoreSimulator's audio service can time out inside AVAudioEngine setup and
        // abort the whole app. Cues are optional; keep the UI available.
        return
        #else
        let session = AVAudioSession.sharedInstance()
        // Respect the silent switch: only ever play in the ambient category, and never
        // hijack a session another feature (video, voice notes) has configured.
        if session.category == .soloAmbient { try? session.setCategory(.ambient, options: [.mixWithOthers]) }
        guard session.category == .ambient, !session.secondaryAudioShouldBeSilencedHint else { return }
        if engine == nil { setUp() }
        guard let engine, let player else { return }
        if buffers[key] == nil { buffers[key] = synth(tones) }
        guard let buffer = buffers[key] else { return }
        if !engine.isRunning { try? engine.start() }
        player.scheduleBuffer(buffer, at: nil, options: [.interrupts])
        if !player.isPlaying { player.play() }
        idleStop?.cancel()
        idleStop = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            self?.player?.stop()
            self?.engine?.pause()
        }
        #endif
    }

    private func setUp() {
        let engine = AVAudioEngine()
        let player = AVAudioPlayerNode()
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
        engine.mainMixerNode.outputVolume = 0.55
        self.engine = engine
        self.player = player
    }

    /// Soft sine chirps with a second harmonic, short attack and exponential decay;
    /// a `noiseBurst` tone is one-pole low-passed noise with a faster decay instead.
    private func synth(_ tones: [ModulaSynthTone]) -> AVAudioPCMBuffer? {
        let rate = format.sampleRate
        let total = tones.reduce(0) { $0 + $1.dur } + Self.tail
        let frames = AVAudioFrameCount(total * rate)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames), let data = buffer.floatChannelData?[0] else { return nil }
        buffer.frameLength = frames
        for i in 0..<Int(frames) { data[i] = 0 }
        var offset = 0
        var phase = 0.0
        var lowPass = 0.0
        var seed: UInt32 = 12345
        for tone in tones {
            let n = Int(tone.dur * rate)
            guard n > 0 else { continue }
            for i in 0..<n {
                let u = Double(i) / Double(n)
                let attack = min(1, Double(i) / (rate * 0.006))
                seed = seed &* 1664525 &+ 1013904223
                let rawNoise = Double(seed) / Double(UInt32.max) * 2 - 1
                let sample: Double
                if tone.noiseBurst {
                    lowPass += 0.18 * (rawNoise - lowPass)
                    sample = lowPass * attack * exp(-u * 6) * tone.gain
                } else {
                    let f = tone.from + (tone.to - tone.from) * u
                    phase += 2 * .pi * f / rate
                    let env = attack * exp(-u * 4.2)
                    sample = (sin(phase) * 0.8 + sin(phase * 2) * 0.2 + rawNoise * tone.noise) * env * tone.gain
                }
                if offset + i < Int(frames) { data[offset + i] += Float(sample) }
            }
            offset += n
        }
        return buffer
    }
}
