import Foundation
import Observation
import SwiftUI
import UIKit

// A Moliboo's own voice (2026-12-13): original procedural synthesis only.
//
// There are no audio files, samples, sampled voices or system sounds here.
// Every cue is a short recipe of sine chirps (with the shared
// synthesiser's second harmonic), a little breath noise, or low-passed
// noise for feet, bubbles and fabric, played through the design system's
// one `ModulaSoundSynthesiser` -- the same ambient, silent-switch-following,
// mix-with-others engine the interface cues and edge-picker tick use, so
// there is never a second audio session to fight a call or a video.
//
// The voice is derived, read-only, from the DNA the server already sent:
// family chooses the body of the sound (a cub thumps, a wisp breathes, an
// orb rings, a sprite flutters), and a stable FNV fingerprint of the DNA
// fields nudges pitch and pace within small bounds. Same Moliboo, same
// voice, on every launch; DNA and the certificate are never written, and
// no name, account or registry identifier is part of the fingerprint.

enum MolibooVoiceCue: String, CaseIterable, Sendable {
    case laugh, giggle, walk, run, wave, jump, land, bathBubbles, sleep
    case boop, dress, undress, sticker, eat, play, greeting, quiet
    case cuddle, spin, yawn, sniff, tease, wake, dance

    /// Locomotion is quiet and easily spammed by an ambient cycle, so it
    /// carries its own longer spacing than a direct answer to a finger.
    var minimumInterval: TimeInterval {
        switch self {
        case .walk, .run: 0.9
        case .laugh, .dance, .bathBubbles, .sleep: 0.7
        case .boop, .giggle, .sniff: 0.18
        default: 0.32
        }
    }

    var isLocomotion: Bool { self == .walk || self == .run }
}

/// Why a sound is being asked for. Ambient life is fenced far harder than
/// a direct answer: a person who tapped their Moliboo may hear the boop
/// under Reduce Motion, but nothing walks or laughs at them unasked there.
enum MolibooSoundOrigin: Sendable { case direct, care, ambient }

/// A World visit's posture, as sound may know it. The World's mode
/// state starts at Companion for presentation only, so Companion
/// alone can never say the visit was resolved -- a pending Focus
/// pre-selection is in no stored mode, and the sound session's
/// server read-backs run in their own task and may confirm first.
/// Unresolved is therefore its own state, never a guessed
/// Companion and never the fence session's nil (no visit at all,
/// which resolves the stored posture): a sound that came from an
/// unresolved visit stays quiet however confirmed the server is.
enum MolibooVisitModeResolution: Equatable, Sendable {
    case unresolved
    case resolved(MolibooMode)
}

struct MolibooSoundFences: Equatable, Sendable {
    var focusOrDND = false
    var dozing = false
    var reduceMotion = false
    var lowPower = false
    var voiceOver = false
    var sceneActive = true
    /// The server Focus read-back has not confirmed a state for this
    /// account yet, or its load failed. Invisible lives only on the
    /// server, so unconfirmed means quiet -- never a guessed online.
    /// Kept apart from focusOrDND so a motion surface reading that
    /// fence is never told a Focus state nobody confirmed. Defaults
    /// to unconfirmed: a caller that supplies no fence, or drops
    /// this field while rebuilding one, gets quiet -- only a
    /// MolibooSoundFenceSession that confirmed both the server
    /// Focus and Quiet Hours read-backs ever clears it.
    var serverFocusUnconfirmed = true
    /// This sound came from a World visit whose posture arrival has
    /// not resolved yet. Confirmation alone does not clear it: the
    /// server read-backs and the visit resolution race, and until
    /// the posture is real the visit may be Focus. Kept apart from
    /// focusOrDND, like the field above, so a motion surface is
    /// never told a Focus state nobody resolved. Only a visit
    /// surface sets it; a sound with no visit (the stored posture)
    /// is judged by the rest of the fence alone.
    var visitModeUnresolved = false

    /// This fence as the alive stage must judge it: the stage's own
    /// conditions only ever add quiet. Nothing a surface confirmed
    /// or fenced -- unconfirmed above all -- is cleared or rebuilt
    /// here, so the full fence a World or Studio session resolved
    /// is the fence the figure sounds under.
    func mergingStage(quietHoursSignal: Bool, dozing: Bool, reduceMotion: Bool,
                      lowPower: Bool, sceneActive: Bool) -> MolibooSoundFences {
        var fences = self
        fences.focusOrDND = fences.focusOrDND || quietHoursSignal
        fences.dozing = fences.dozing || dozing
        fences.reduceMotion = fences.reduceMotion || reduceMotion
        fences.lowPower = fences.lowPower || lowPower
        fences.sceneActive = fences.sceneActive && sceneActive
        return fences
    }

    /// Whether the World mode edge reel may tick under this fence.
    /// The reel's tick does not go through `MolibooSounds`, so it
    /// must read the full fence a stage sound is judged by, never
    /// the view's local Focus kind: once the server read-back
    /// loads that kind is only online, idle or invisible, so it
    /// can never exclude Quiet Hours / Do Not Disturb, and it
    /// knows nothing of the session's confirmation. Resolved
    /// visit, server confirmed, not `focusOrDND` (the visit Focus
    /// posture, quiet hours and the Invisible mask together) and
    /// not dozing -- the stage's dozing is passed in, because a
    /// session fence never carries it. The person's reel-sounds
    /// toggle stays at the call site, and the tick itself still
    /// gates VoiceOver.
    func allowsModeReelTick(stageDozing: Bool) -> Bool {
        !visitModeUnresolved && !serverFocusUnconfirmed
            && !focusOrDND && !dozing && !stageDozing
    }
}

/// The one pure decision, tested without audio hardware.
enum MolibooSoundGate {
    static func shouldSound(cue: MolibooVoiceCue, origin: MolibooSoundOrigin,
                            enabled: Bool, volume: Double,
                            fences: MolibooSoundFences,
                            secondsSinceSameCue: TimeInterval?,
                            ambientProtected: Bool = false) -> Bool {
        guard enabled, volume > 0.001, fences.sceneActive, !fences.voiceOver,
              !fences.serverFocusUnconfirmed,
              !fences.visitModeUnresolved else { return false }
        // Focus and Do Not Disturb mean quiet, without exception.
        guard !fences.focusOrDND else { return false }
        // Falling asleep may sigh once; a dozing Moliboo makes no other sound.
        if fences.dozing, cue != .sleep { return false }
        if origin == .ambient {
            // The one sleep sigh is the dozing onset itself.
            guard !fences.reduceMotion, !fences.lowPower,
                  !fences.dozing || cue == .sleep,
                  !ambientProtected else { return false }
        }
        // No motion, no motion sound: locomotion and spinning never sound
        // for a held Reduce Motion pose.
        if fences.reduceMotion, cue.isLocomotion || cue == .spin || cue == .jump { return false }
        if let secondsSinceSameCue, secondsSinceSameCue < cue.minimumInterval { return false }
        return true
    }
}

/// One being's bounded voice. Values, not a store: callers derive it from
/// the resident DNA they already hold.
struct MolibooVoice: Equatable, Sendable {
    var family: String
    /// Stable across launches and devices; never Swift's randomised Hasher.
    var fingerprint: UInt64
    var pitch: Double      // 0.92...1.09 around the family base
    var pace: Double       // 0.9...1.12, from temperament energy
    var brightness: Double // breath-noise amount, family-led

    var baseFrequency: Double {
        switch family {
        case "cub": 392
        case "puff": 523
        case "orb": 587
        case "wisp": 494
        case "sprite": 659
        default: 494
        }
    }

    static func derive(dna: MolibooGenesisDNA?) -> MolibooVoice? {
        guard let dna, let body = dna.body?.lowercased(),
              ["cub", "puff", "orb", "wisp", "sprite"].contains(body) else { return nil }
        let t = dna.v2Traits
        let fields: [String] = [
            body, dna.silhouette ?? "", dna.eyes ?? "", dna.paletteName ?? "",
            dna.palettePrimary ?? "", dna.paletteSecondary ?? "", dna.paletteAccent ?? "",
            String(dna.curiosity ?? -1), String(dna.energy ?? -1),
            String(dna.sociability ?? -1), dna.humour ?? "", dna.patience ?? "",
            t?.motif ?? "", t?.bodyShape ?? "", String(t?.widthStep ?? 0),
            String(t?.heightStep ?? 0), t?.eyeSet ?? "", t?.mouthSet ?? "",
            t?.ramp ?? "", t?.pattern ?? "", t?.texture ?? "", t?.posture ?? "",
            t?.crest ?? "", t?.ears ?? "", t?.wings ?? "", t?.tailTrail ?? "",
        ]
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in fields.joined(separator: "|").utf8 {
            hash ^= UInt64(byte)
            hash &*= 0x0000_0100_0000_01b3
        }
        let unit = Double(hash % 10_000) / 9_999
        let energy = min(100, max(0, Double(dna.energy ?? 50))) / 100
        let breath: Double = switch body {
        case "wisp": 0.12
        case "puff": 0.07
        case "cub": 0.045
        case "sprite": 0.03
        default: 0.015   // an orb rings clean
        }
        return MolibooVoice(family: body, fingerprint: hash,
                            pitch: 0.92 + unit * 0.17,
                            pace: 0.9 + energy * 0.22,
                            brightness: breath)
    }

    // MARK: Recipes

    private func tone(_ from: Double, _ to: Double, _ dur: Double,
                      _ gain: Double, noise: Double? = nil) -> ModulaSynthTone {
        let base = baseFrequency * pitch
        return ModulaSynthTone(from: base * from, to: base * to,
                               dur: dur / pace, gain: gain,
                               noise: noise ?? brightness)
    }
    private func gap(_ dur: Double) -> ModulaSynthTone {
        ModulaSynthTone(from: 1, to: 1, dur: dur / pace, gain: 0)
    }
    private func noise(_ dur: Double, _ gain: Double) -> ModulaSynthTone {
        ModulaSynthTone(from: 0, to: 0, dur: dur, gain: gain, noiseBurst: true)
    }

    /// The recipe for a cue. `travelSeconds` sizes footsteps to the journey
    /// the stage is really making, capped so a long crossing never becomes
    /// a drum loop; every other cue is under a second and a quarter.
    func tones(_ cue: MolibooVoiceCue, travelSeconds: Double = 0) -> [ModulaSynthTone] {
        switch cue {
        case .laugh:
            // Five little syllables, up then settling -- a laugh, not a jingle.
            return [1.22, 1.46, 1.34, 1.56, 1.28].flatMap {
                [tone($0, $0 * 0.82, 0.085, 0.24), gap(0.035)]
            }
        case .giggle:
            return [1.35, 1.52, 1.40].flatMap {
                [tone($0, $0 * 0.86, 0.07, 0.20), gap(0.03)]
            }
        case .walk, .run:
            return steps(fast: cue == .run, seconds: travelSeconds)
        case .wave:
            return [tone(1.0, 1.35, 0.10, 0.18), gap(0.04), tone(1.35, 1.18, 0.12, 0.16)]
        case .greeting:
            return [tone(0.92, 1.22, 0.11, 0.19), gap(0.035),
                    tone(1.22, 1.48, 0.10, 0.18), gap(0.035), tone(1.36, 1.24, 0.14, 0.16)]
        case .jump:
            // Crouch, rise, the held top of the arc, then the real landing.
            return [tone(0.78, 0.70, 0.08, 0.10), tone(0.95, 1.75, 0.20, 0.20),
                    gap(0.30), noise(0.07, 0.20), tone(0.62, 0.55, 0.10, 0.12)]
        case .land:
            return [noise(0.07, 0.20), tone(0.62, 0.54, 0.11, 0.13)]
        case .bathBubbles:
            // Bubbles rising at uneven sizes, then a pleased shake.
            var out: [ModulaSynthTone] = []
            for (i, p) in [1.5, 1.9, 1.35, 2.2, 1.7, 2.45, 1.55].enumerated() {
                out.append(tone(p, p * 1.45, 0.055, 0.15, noise: 0.02))
                out.append(gap(i % 2 == 0 ? 0.055 : 0.09))
            }
            out.append(noise(0.16, 0.13))
            return out
        case .sleep:
            return [tone(0.88, 0.66, 0.34, 0.12, noise: brightness + 0.05),
                    gap(0.10), tone(0.66, 0.58, 0.30, 0.08, noise: brightness + 0.05)]
        case .yawn:
            return [tone(0.72, 1.05, 0.22, 0.13, noise: brightness + 0.06),
                    tone(1.05, 0.64, 0.30, 0.12, noise: brightness + 0.06)]
        case .boop:
            return [tone(1.15, 1.85, 0.065, 0.24), tone(1.55, 1.30, 0.07, 0.12)]
        case .cuddle:
            return [tone(0.86, 1.08, 0.16, 0.16), gap(0.05), tone(1.08, 0.96, 0.20, 0.14)]
        case .dress:
            return [noise(0.13, 0.11), tone(1.2, 1.6, 0.09, 0.16), tone(1.8, 1.8, 0.08, 0.10)]
        case .undress:
            return [noise(0.13, 0.11), tone(1.45, 1.05, 0.11, 0.14)]
        case .sticker:
            // A peel, then a soft stick.
            return [noise(0.09, 0.10), tone(1.7, 2.2, 0.07, 0.13, noise: 0.02),
                    gap(0.04), noise(0.05, 0.14)]
        case .eat:
            return (0..<4).flatMap { _ in
                [noise(0.055, 0.16), tone(0.72, 0.60, 0.07, 0.10), gap(0.09)]
            } + [tone(1.05, 1.30, 0.12, 0.15)]
        case .play:
            return [tone(1.0, 1.5, 0.09, 0.18), gap(0.03), tone(1.5, 1.25, 0.08, 0.16),
                    gap(0.03), tone(1.25, 1.8, 0.13, 0.18)]
        case .dance:
            return [1.0, 1.25, 1.5, 1.25, 1.68, 1.5].flatMap {
                [tone($0, $0, 0.10, 0.17), gap(0.045)]
            }
        case .spin:
            return [tone(0.9, 1.9, 0.24, 0.14, noise: brightness + 0.05),
                    tone(1.9, 1.15, 0.22, 0.13, noise: brightness + 0.05),
                    tone(1.35, 1.55, 0.09, 0.15)]
        case .sniff:
            return [noise(0.07, 0.10), gap(0.07), noise(0.07, 0.12),
                    gap(0.05), tone(1.2, 1.42, 0.09, 0.13)]
        case .tease:
            return [tone(1.3, 1.12, 0.09, 0.17), gap(0.05), tone(1.42, 1.18, 0.11, 0.17)]
        case .wake:
            return [tone(0.70, 0.95, 0.18, 0.12, noise: brightness + 0.04),
                    tone(0.95, 1.30, 0.14, 0.16)]
        case .quiet:
            // Shy or settled, never a sad punishment sound.
            return [tone(0.92, 0.80, 0.18, 0.10)]
        }
    }

    private func steps(fast: Bool, seconds: Double) -> [ModulaSynthTone] {
        let span = min(2.4, max(fast ? 0.4 : 0.7, seconds.isFinite ? seconds : 0))
        let interval = (fast ? 0.19 : 0.34) / pace
        let count = max(2, Int(span / interval))
        var out: [ModulaSynthTone] = []
        for i in 0..<count {
            let other = i % 2 == 1
            let before = out.count
            switch family {
            case "cub":   // soft paws on the ground
                out.append(noise(0.06, fast ? 0.17 : 0.13))
                out.append(tone(other ? 0.42 : 0.38, 0.34, 0.05, 0.07, noise: 0))
            case "puff":  // a hover bobbing, no feet invented
                out.append(tone(other ? 0.82 : 0.74, 0.66, 0.09, 0.09))
            case "orb":   // fins, a glassy tick
                out.append(tone(other ? 2.1 : 1.9, 1.7, 0.06, 0.08, noise: 0))
            case "wisp":  // a glide breathing past
                out.append(noise(fast ? 0.12 : 0.18, 0.07))
            default:      // sprite wings
                out.append(noise(0.045, 0.10)); out.append(gap(0.035))
                out.append(noise(0.045, 0.08))
            }
            let used = out[before...].reduce(0) { $0 + $1.dur }
            if i < count - 1 { out.append(gap(max(0.02, interval - min(used, interval - 0.02)))) }
        }
        return out
    }
}

// MARK: - Account-keyed settings

struct MolibooSoundSettings: Codable, Equatable, Sendable {
    var enabled = true
    var volume = 0.8
}

/// Volume and off, per account, purged with the account (the prefix is in
/// `AccountScopedDefaultsPurge`). Persistence happens inside mutations
/// only, so a reset store can never resurrect a departed identity's key.
/// A first activation inherits the old device-wide Moliboo sounds toggle,
/// so nobody who turned sounds off hears them again.
@MainActor @Observable
final class MolibooSoundSettingsStore {
    static let shared = MolibooSoundSettingsStore()
    static let keyPrefix = "moliboo.voice.settings.v1."

    private let defaults: UserDefaults
    private(set) var accountID: String?
    private(set) var settings = MolibooSoundSettings()

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func activate(accountID: String) {
        guard !accountID.isEmpty, self.accountID != accountID else { return }
        self.accountID = accountID
        if let held = defaults.data(forKey: Self.keyPrefix + accountID)
            .flatMap({ try? JSONDecoder().decode(MolibooSoundSettings.self, from: $0) }) {
            settings = MolibooSoundSettings(enabled: held.enabled,
                                            volume: min(1, max(0, held.volume)))
        } else {
            settings = MolibooSoundSettings(
                enabled: defaults.object(forKey: ModulaMascotSettings.soundsKey) as? Bool ?? true)
        }
    }

    func resetForAccountChange() { accountID = nil; settings = MolibooSoundSettings() }

    func setEnabled(_ on: Bool) { settings.enabled = on; persist() }
    func setVolume(_ volume: Double) {
        settings.volume = min(1, max(0, volume.isFinite ? volume : 0.8)); persist()
    }

    private func persist() {
        guard let accountID, let data = try? JSONEncoder().encode(settings) else { return }
        defaults.set(data, forKey: Self.keyPrefix + accountID)
    }
}

// MARK: - The real Focus fence, off the stage

/// What quiets a Moliboo sound away from the World stage: the
/// Moliboo's own Focus posture, Do Not Disturb / quiet hours, and
/// the server-confirmed Invisible mask. Pure, so it is tested
/// without a network; `known` is a caller's already-resolved fence
/// (the World's visit mode, which a stored mode cannot see).
enum MolibooSoundFenceResolver {
    /// The posture this being is in off stage: its World
    /// conversation's remembered mode, else the home default -- the
    /// same stores the stage visit resolves from.
    static func mode(registryID: String?,
                     store: MolibooModeStore = MolibooModeStore()) -> MolibooMode {
        guard let registryID, !registryID.isEmpty else { return store.homeDefault }
        return store.mode(forConversation: "world.\(registryID)") ?? store.homeDefault
    }

    /// A nil mode is an unresolved visit: it contributes no Focus
    /// claim either way, and the fence's own unresolved field is
    /// what keeps that visit quiet.
    static func focusOrDND(mode: MolibooMode?, serverFocus: PresenceFocus?,
                           quietActive: Bool, known: Bool = false) -> Bool {
        known || mode == .focus || quietActive
            || serverFocus?.invisible == true
            || serverFocus?.effectiveStatus == .invisible
    }
}

/// One surface's read of the server Focus state, for sound fences
/// only. It reads the same two canonical endpoints the tab bar and
/// the World load: a confirmed load mirrors the server Quiet Hours
/// (Do Not Disturb) and carries the Invisible mask. It FAILS CLOSED:
/// until both read-backs confirm a state for this account -- and on
/// any failure, including a reload after an earlier success -- the
/// fence is unconfirmed and the gate stays quiet, because Invisible
/// exists only on the server and an absent answer is not an online
/// one. Keyed by account and generation, so nothing confirmed (or
/// still in flight) for one identity fences the next. The shared
/// session is loaded with the account for the legacy mascot cues,
/// which have no surface of their own to load one.
@MainActor @Observable
final class MolibooSoundFenceSession {
    static let shared = MolibooSoundFenceSession()
    typealias Transport = FocusSession.Transport

    private(set) var focus: PresenceFocus?
    private(set) var serverConfirmed = false
    private var accountID: String?
    private var generation = 0

    /// Synchronous bind, called from the account-change funnel before
    /// any load is scheduled: the departed identity's confirmed state
    /// stops fencing (or unfencing) sounds in the same instant.
    func activate(accountID: String) {
        guard !accountID.isEmpty, self.accountID != accountID else { return }
        generation += 1
        self.accountID = accountID; focus = nil; serverConfirmed = false
    }

    func resetForAccountChange() {
        generation += 1
        accountID = nil; focus = nil; serverConfirmed = false
    }

    func load(client: GreenfieldClient, accountID: String?) async {
        await load(accountID: accountID) { @MainActor (method, path, body) in
            try await client.authenticatedJSON(method, path: path, body: body)
        }
    }

    func load(accountID: String?, transport: Transport) async {
        guard let accountID, !accountID.isEmpty else { resetForAccountChange(); return }
        activate(accountID: accountID)
        // Every load re-earns its confirmation: quiet while it is in
        // flight, and a failure drops the earlier state rather than
        // sounding on a read-back the server may have moved past.
        generation += 1
        let token = generation
        focus = nil; serverConfirmed = false
        do {
            let focusValue = try await transport("GET", FocusSession.focusPath, nil)
            let decodedFocus = try GreenfieldValueDecoder.decode(PresenceFocus.self, from: focusValue)
            let preferencesValue = try await transport("GET", PushAPI.preferences, nil)
            let preferences = try GreenfieldValueDecoder.decode(PushPreferences.self, from: preferencesValue)
            guard token == generation, self.accountID == accountID else { return }
            QuietHoursWindow.mirror(preferences.quietHours)
            focus = decodedFocus; serverConfirmed = true
        } catch {
            guard token == generation, self.accountID == accountID else { return }
            focus = nil; serverConfirmed = false
        }
    }

    /// A Focus change the tab bar just had the server confirm, for the
    /// same account this session already confirmed: turning Invisible
    /// on quiets the legacy cues at once, not at the next load. It
    /// never confirms an unconfirmed session on its own -- the Quiet
    /// Hours read-back is still owed.
    func adoptConfirmedFocus(_ confirmed: PresenceFocus?, accountID: String?) {
        guard serverConfirmed, let confirmed, let accountID,
              accountID == self.accountID else { return }
        focus = confirmed
    }

    /// `visitMode` is a World visit's own resolution when a surface
    /// came from one (the World, and the Studio or stickers it
    /// opened -- a pre-selection is never in the stored mode):
    /// resolved fences by that posture, unresolved stays quiet
    /// without consulting a stored or guessed mode. Nil is no visit
    /// at all and resolves the stored posture.
    /// `knownFocusOrDND` only ever adds quiet: a motion surface's
    /// local fallback can fence a sound, never confirm one.
    func fences(registryID: String?, visitMode: MolibooVisitModeResolution? = nil,
                knownFocusOrDND: Bool = false,
                reduceMotion: Bool, sceneActive: Bool,
                now: Date = Date()) -> MolibooSoundFences {
        let mode: MolibooMode?
        let visitModeUnresolved: Bool
        switch visitMode {
        case .some(.resolved(let resolved)):
            mode = resolved; visitModeUnresolved = false
        case .some(.unresolved):
            mode = nil; visitModeUnresolved = true
        case nil:
            mode = MolibooSoundFenceResolver.mode(registryID: registryID)
            visitModeUnresolved = false
        }
        return MolibooSoundFences(
            focusOrDND: MolibooSoundFenceResolver.focusOrDND(
                mode: mode,
                serverFocus: focus,
                quietActive: ModulaFocus.quietActive(now: now),
                known: knownFocusOrDND),
            reduceMotion: reduceMotion,
            lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled,
            sceneActive: sceneActive,
            serverFocusUnconfirmed: !serverConfirmed,
            visitModeUnresolved: visitModeUnresolved)
    }
}

// MARK: - The service

/// The one door every Moliboo sound goes through. The shared synthesiser
/// interrupts rather than overlaps, this service rate-limits each cue and
/// protects a direct answer from ambient life talking over it, and the
/// gate above owns Focus, dozing, Reduce Motion, Low Power and VoiceOver.
/// The silent switch, other apps' audio and calls are the synthesiser's
/// ambient-session rules, unchanged.
@MainActor
enum MolibooSounds {
    private static var lastAt: [MolibooVoiceCue: Date] = [:]
    private static var protectedUntil: Date?

    /// Tones at the person's volume, and the cache bucket that volume
    /// falls in: the synthesiser caches buffers by key, so a changed
    /// volume must never replay the old buffer.
    static func scaled(_ tones: [ModulaSynthTone], volume: Double) -> [ModulaSynthTone] {
        tones.map { var t = $0; t.gain *= pow(volume, 1.4); return t }
    }
    static func volumeBucket(_ volume: Double) -> Int { Int(volume * 20) }

    /// The one admission every Moliboo sound passes, voice and legacy
    /// mascot cue alike: the account's enabled and volume, Focus, Do
    /// Not Disturb, Invisible, an unconfirmed server Focus, dozing,
    /// Reduce Motion, Low Power, VoiceOver, the scene, the cue's rate
    /// limit and ambient protection. Nil is quiet.
    private static func admit(cue: MolibooVoiceCue, origin: MolibooSoundOrigin,
                              fences: MolibooSoundFences, now: Date) -> MolibooSoundSettings? {
        var fences = fences
        // The mirrored Quiet Hours truth is merged here too, so a
        // fence resolved a moment before the window starts still
        // cannot sound inside it.
        if ModulaFocus.quietActive(now: now) { fences.focusOrDND = true }
        fences.voiceOver = fences.voiceOver || UIAccessibility.isVoiceOverRunning
        let settings = MolibooSoundSettingsStore.shared.settings
        guard MolibooSoundGate.shouldSound(
            cue: cue, origin: origin, enabled: settings.enabled,
            volume: settings.volume, fences: fences,
            secondsSinceSameCue: lastAt[cue].map { now.timeIntervalSince($0) },
            ambientProtected: protectedUntil.map { $0 > now } ?? false) else { return nil }
        lastAt[cue] = now
        return settings
    }

    private static func protect(origin: MolibooSoundOrigin, tones: [ModulaSynthTone], now: Date) {
        if origin != .ambient {
            protectedUntil = now.addingTimeInterval(tones.reduce(0) { $0 + $1.dur } + 0.25)
        }
    }

    /// Fences are required, and an unsupplied fence is unconfirmed,
    /// so nothing can quietly bypass Focus, Do Not Disturb or
    /// Invisible. Every surface passes a MolibooSoundFenceSession's
    /// full fence; the stage only merges its own conditions in.
    static func play(_ cue: MolibooVoiceCue, voice: MolibooVoice?,
                     origin: MolibooSoundOrigin = .direct,
                     fences: MolibooSoundFences,
                     travelSeconds: Double = 0, now: Date = Date()) {
        guard let voice,
              let settings = admit(cue: cue, origin: origin, fences: fences, now: now)
        else { return }
        let tones = scaled(voice.tones(cue, travelSeconds: travelSeconds),
                           volume: settings.volume)
        protect(origin: origin, tones: tones, now: now)
        let steps = cue.isLocomotion ? tones.count : 0
        ModulaSoundSynthesiser.shared.play(
            key: "moliboo.\(voice.fingerprint).\(cue.rawValue).\(volumeBucket(settings.volume)).\(steps)",
            tones: tones)
    }

    /// A legacy mascot cue's own tones through the same admission as
    /// the voice, judged as its nearest voice cue: no second door,
    /// no unscaled volume, no Focus or Invisible bypass.
    static func playFenced(key: String, gateCue: MolibooVoiceCue,
                           origin: MolibooSoundOrigin = .direct,
                           tones: [ModulaSynthTone], fences: MolibooSoundFences,
                           now: Date = Date()) {
        guard let settings = admit(cue: gateCue, origin: origin, fences: fences, now: now)
        else { return }
        let tones = scaled(tones, volume: settings.volume)
        protect(origin: origin, tones: tones, now: now)
        ModulaSoundSynthesiser.shared.play(
            key: "\(key).\(volumeBucket(settings.volume))", tones: tones)
    }
}

/// Settings rows for the voice: off, volume, and hearing the real being.
/// The preview is the resident's own giggle or no button at all.
struct MolibooSoundSettingsRows: View {
    var voice: MolibooVoice?
    var registryID: String? = nil
    @Environment(AppEnvironment.self) private var app
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var store = MolibooSoundSettingsStore.shared
    @State private var fenceSession = MolibooSoundFenceSession()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: Binding(get: { store.settings.enabled },
                                 set: { store.setEnabled($0) })) {
                HStack(spacing: 12) {
                    SettingsIconTile(symbol: "speaker.wave.2.fill")
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Moliboo sounds").font(.body.weight(.medium))
                        Text("Their own little voice. Follows the silent switch")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .accessibilityIdentifier("moliboo.hub.sounds")
            if store.settings.enabled {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 10) {
                        Image(systemName: "speaker.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                        Slider(value: Binding(get: { store.settings.volume },
                                              set: { store.setVolume($0) }), in: 0...1)
                            .accessibilityLabel("Moliboo sound volume")
                            .accessibilityIdentifier("moliboo.hub.sounds.volume")
                        Image(systemName: "speaker.wave.3.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                    if let voice {
                        HStack {
                            Spacer()
                            Button {
                                HapticEngine.shared.play(.selection)
                                MolibooSounds.play(.giggle, voice: voice,
                                                   fences: fenceSession.fences(
                                                       registryID: registryID,
                                                       reduceMotion: reduceMotion,
                                                       sceneActive: scenePhase == .active))
                            } label: {
                                Label("Hear it", systemImage: "waveform")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.primary)
                                    .padding(.horizontal, 13)
                                    .padding(.vertical, 7)
                                    .background(Color.primary.opacity(0.08), in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("moliboo.hub.sounds.preview")
                        }
                    }
                }
                .padding(.top, 2)
            }
        }
        .task(id: app.auth.account?.accountId) {
            await fenceSession.load(client: app.client, accountID: app.auth.account?.accountId)
        }
    }
}
