import Foundation

// Alive Moliboo A2 — Swift evaluator for Modula-owned Rig v1.
//
// `Tools/moliboo/rig/rig.mjs` is the normative reference semantics (A1);
// this file is a deliberate, thin port of its evaluator, springs and hit
// test, pinned to `Tools/moliboo/rig/tests/golden-frames.json` by
// `AliveMolibooRigTests`. It does not invent iOS-shaped motion: layer
// order, easing, clamping, slot swaps and rounding follow the reference
// so Swift, Kotlin and TypeScript can be the same being.
//
// Full rig validation (cycles, budgets, references, identity fences)
// stays with the A1 validator; decoding here refuses an unknown schema
// and otherwise degrades safely — an unknown bone or clip is skipped,
// never a crash and never a substitute being. A rig is data: no code,
// no certificate, no DNA and no personal name lives in it.

/// One 2D transform in the shipped figure-size convention: fractions of
/// figure size from the canvas centre, x right, y down, degrees clockwise.
struct MolibooRigTransform: Codable, Equatable, Sendable {
    var x: Double = 0
    var y: Double = 0
    var rotationDeg: Double = 0
    var scaleX: Double = 1
    var scaleY: Double = 1
    var opacity: Double = 1

    subscript(channel: String) -> Double {
        get {
            switch channel {
            case "x": return x
            case "y": return y
            case "rotationDeg": return rotationDeg
            case "scaleX": return scaleX
            case "scaleY": return scaleY
            case "opacity": return opacity
            default: return 0
            }
        }
        set {
            switch channel {
            case "x": x = newValue
            case "y": y = newValue
            case "rotationDeg": rotationDeg = newValue
            case "scaleX": scaleX = newValue
            case "scaleY": scaleY = newValue
            case "opacity": opacity = newValue
            default: break
            }
        }
    }
}

/// Partial channel set as written in a bone's `rest`.
struct MolibooRigChannels: Codable, Equatable, Sendable {
    var x: Double?
    var y: Double?
    var rotationDeg: Double?
    var scaleX: Double?
    var scaleY: Double?
    var opacity: Double?

    var resolved: MolibooRigTransform {
        MolibooRigTransform(x: x ?? 0, y: y ?? 0, rotationDeg: rotationDeg ?? 0,
                            scaleX: scaleX ?? 1, scaleY: scaleY ?? 1, opacity: opacity ?? 1)
    }
}

/// Bounded motion parameters. Same clip, different creature — this is
/// where DNA becomes motion, within the A1 bounds so no value breaks a joint.
struct MolibooRigPersonality: Equatable, Sendable {
    var tempo: Double
    var amplitude: Double
    var bounce: Double
    var blinkInterval: Double
    var gazeLag: Double
    var curiosity: Double
    var shyness: Double
    var mischief: Double
    var recovery: Double

    static let neutral = MolibooRigPersonality(
        tempo: 1, amplitude: 1, bounce: 0.5, blinkInterval: 3.7, gazeLag: 0.14,
        curiosity: 0.5, shyness: 0.3, mischief: 0.3, recovery: 1)

    var patch: MolibooRigPersonalityPatch {
        MolibooRigPersonalityPatch(tempo: tempo, amplitude: amplitude, bounce: bounce,
                                   blinkInterval: blinkInterval, gazeLag: gazeLag,
                                   curiosity: curiosity, shyness: shyness,
                                   mischief: mischief, recovery: recovery)
    }
}

/// A personality as it may appear in JSON or as a caller override: any
/// subset, merged over the rig's own and then clamped to the A1 bounds.
struct MolibooRigPersonalityPatch: Codable, Equatable, Sendable {
    var tempo: Double?
    var amplitude: Double?
    var bounce: Double?
    var blinkInterval: Double?
    var gazeLag: Double?
    var curiosity: Double?
    var shyness: Double?
    var mischief: Double?
    var recovery: Double?

    init(tempo: Double? = nil, amplitude: Double? = nil, bounce: Double? = nil,
         blinkInterval: Double? = nil, gazeLag: Double? = nil, curiosity: Double? = nil,
         shyness: Double? = nil, mischief: Double? = nil, recovery: Double? = nil) {
        self.tempo = tempo; self.amplitude = amplitude; self.bounce = bounce
        self.blinkInterval = blinkInterval; self.gazeLag = gazeLag; self.curiosity = curiosity
        self.shyness = shyness; self.mischief = mischief; self.recovery = recovery
    }

    /// `{...rig.personality, ...override}` in the reference.
    func merged(over base: MolibooRigPersonalityPatch?) -> MolibooRigPersonalityPatch {
        MolibooRigPersonalityPatch(
            tempo: tempo ?? base?.tempo, amplitude: amplitude ?? base?.amplitude,
            bounce: bounce ?? base?.bounce, blinkInterval: blinkInterval ?? base?.blinkInterval,
            gazeLag: gazeLag ?? base?.gazeLag, curiosity: curiosity ?? base?.curiosity,
            shyness: shyness ?? base?.shyness, mischief: mischief ?? base?.mischief,
            recovery: recovery ?? base?.recovery)
    }

    var clamped: MolibooRigPersonality {
        func c(_ value: Double?, _ neutral: Double, _ lo: Double, _ hi: Double) -> Double {
            let v = (value?.isFinite == true) ? value! : neutral
            return min(hi, max(lo, v))
        }
        let n = MolibooRigPersonality.neutral
        return MolibooRigPersonality(
            tempo: c(tempo, n.tempo, 0.7, 1.4), amplitude: c(amplitude, n.amplitude, 0.5, 1.3),
            bounce: c(bounce, n.bounce, 0, 1), blinkInterval: c(blinkInterval, n.blinkInterval, 2.2, 6.5),
            gazeLag: c(gazeLag, n.gazeLag, 0.04, 0.35), curiosity: c(curiosity, n.curiosity, 0, 1),
            shyness: c(shyness, n.shyness, 0, 1), mischief: c(mischief, n.mischief, 0, 1),
            recovery: c(recovery, n.recovery, 0.5, 1.5))
    }
}

struct MolibooRig: Codable, Equatable, Sendable {
    struct Bone: Codable, Equatable, Sendable {
        var id: String
        var parent: String?
        var rest: MolibooRigChannels?
        var limits: [String: [Double]]?
    }
    struct Part: Codable, Equatable, Sendable {
        var id: String
        var kind: String
        var ref: String
        var size: [Double]
        var pivot: [Double]?
        var paletteRole: String?
    }
    struct Slot: Codable, Equatable, Sendable {
        var id: String
        var bone: String
        var drawOrder: Double
        var defaultPart: String?
    }
    struct Anchor: Codable, Equatable, Sendable {
        var id: String
        var bone: String
        var x: Double?
        var y: Double?
        var rotationDeg: Double?
        var drawOrder: Double?
        var inheritSpring: Bool?
    }
    struct HitRegion: Codable, Equatable, Sendable {
        struct Shape: Codable, Equatable, Sendable {
            var type: String
            var x: Double?
            var y: Double?
            var w: Double
            var h: Double
        }
        var id: String
        var bone: String
        var priority: Double?
        var shape: Shape
    }
    struct Spring: Codable, Equatable, Sendable {
        var id: String
        var bone: String
        var channel: String
        var stiffness: Double
        var damping: Double
        var max: Double
    }
    struct Clip: Codable, Equatable, Sendable {
        struct Key: Codable, Equatable, Sendable {
            var t: Double
            var v: Double
            var ease: String?
        }
        struct Track: Codable, Equatable, Sendable {
            var bone: String
            var channel: String
            var keys: [Key]
        }
        struct SlotKey: Codable, Equatable, Sendable {
            var t: Double
            var part: String?
        }
        struct SlotTrack: Codable, Equatable, Sendable {
            var slot: String
            var keys: [SlotKey]
        }
        var id: String
        var layer: String
        var blend: String
        var duration: Double
        var loop: Bool?
        var tempoScaled: Bool?
        var personalityScaled: Bool?
        var tracks: [Track]?
        var slotTracks: [SlotTrack]?
    }
    struct Gaze: Codable, Equatable, Sendable {
        var pupilBones: [String]?
        var faceBone: String?
        var maxPupil: Double?
        var maxFace: Double?
        var maxFaceDeg: Double?
    }
    struct Blink: Codable, Equatable, Sendable {
        var bones: [String]?
        var closedScaleY: Double?
    }

    var schemaVersion: String
    var rigVersion: String
    var id: String
    var family: String
    var modules: [String]?
    var bones: [Bone]
    var slots: [Slot]?
    var parts: [Part]?
    var anchors: [Anchor]?
    var hitRegions: [HitRegion]?
    var springs: [Spring]?
    var clips: [Clip]?
    var gaze: Gaze?
    var blink: Blink?
    var expressions: [String]?
    var personality: MolibooRigPersonalityPatch?

    static let schemaVersion = "modula.moliboo.rig.1"

    enum DecodeError: Error, Equatable {
        case unsupportedSchema(String)
    }

    static func decode(_ data: Data) throws -> MolibooRig {
        let rig = try JSONDecoder().decode(MolibooRig.self, from: data)
        guard rig.schemaVersion == schemaVersion else {
            throw DecodeError.unsupportedSchema(rig.schemaVersion)
        }
        return rig
    }

    /// The one A2 proof family, bundled from the single A1 source file
    /// (`Tools/moliboo/rig/examples/grounded-blob.rig.json`) so the app
    /// can never drift from the golden frames. Nil, honestly, if missing.
    static func groundedBlobPrototype(bundle: Bundle = .main) -> MolibooRig? {
        bundled("grounded-blob.rig", bundle: bundle)
    }

    /// One bundled family rig, from the single source in
    /// `Tools/moliboo/rig/examples`. Nil, honestly, if missing or refused.
    static func bundled(_ resource: String, bundle: Bundle = .main) -> MolibooRig? {
        guard let url = bundle.url(forResource: resource, withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return try? decode(data)
    }
}

struct MolibooRigPlaying: Codable, Equatable, Sendable {
    var clip: String
    var time: Double
    var weight: Double

    init(clip: String, time: Double = 0, weight: Double = 1) {
        self.clip = clip; self.time = time; self.weight = weight
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        clip = try c.decode(String.self, forKey: .clip)
        time = try c.decodeIfPresent(Double.self, forKey: .time) ?? 0
        weight = try c.decodeIfPresent(Double.self, forKey: .weight) ?? 1
    }

    private enum CodingKeys: String, CodingKey { case clip, time, weight }
}

struct MolibooRigPoint: Codable, Equatable, Sendable {
    var x: Double
    var y: Double
}

struct MolibooRigInput: Codable, Equatable, Sendable {
    var playing: [MolibooRigPlaying] = []
    var personality: MolibooRigPersonalityPatch?
    var gaze: MolibooRigPoint?
    var blink: Double = 0
    var springOffsets: [String: Double] = [:]

    init(playing: [MolibooRigPlaying] = [], personality: MolibooRigPersonalityPatch? = nil,
         gaze: MolibooRigPoint? = nil, blink: Double = 0, springOffsets: [String: Double] = [:]) {
        self.playing = playing; self.personality = personality; self.gaze = gaze
        self.blink = blink; self.springOffsets = springOffsets
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        playing = try c.decodeIfPresent([MolibooRigPlaying].self, forKey: .playing) ?? []
        personality = try c.decodeIfPresent(MolibooRigPersonalityPatch.self, forKey: .personality)
        gaze = try c.decodeIfPresent(MolibooRigPoint.self, forKey: .gaze)
        blink = try c.decodeIfPresent(Double.self, forKey: .blink) ?? 0
        springOffsets = try c.decodeIfPresent([String: Double].self, forKey: .springOffsets) ?? [:]
    }

    private enum CodingKeys: String, CodingKey { case playing, personality, gaze, blink, springOffsets }
}

struct MolibooRigFrame: Equatable, Sendable {
    var pose: [String: MolibooRigTransform]
    var slots: [String: String?]
    var world: [String: MolibooRigTransform]
    var personality: MolibooRigPersonality
}

enum MolibooRigEvaluator {
    /// Fixed by the format, not by a rig: a blink must never fight a wink
    /// by reordering, and wardrobe always rides the finished body.
    static let layers = ["locomotion", "expression", "gaze", "blink", "springs", "wardrobe", "effects"]
    static let channels = ["x", "y", "rotationDeg", "scaleX", "scaleY", "opacity"]

    private static func clamp(_ v: Double, _ lo: Double, _ hi: Double) -> Double {
        min(hi, max(lo, v))
    }

    private static func ease(_ name: String?, _ t: Double) -> Double {
        switch name ?? "easeInOut" {
        case "linear": return t
        case "easeIn": return t * t
        case "easeOut": return 1 - (1 - t) * (1 - t)
        case "step": return 0
        default: // easeInOut, and the reference default for a missing ease
            return t < 0.5 ? 2 * t * t : 1 - pow(-2 * t + 2, 2) / 2
        }
    }

    static func restPose(_ rig: MolibooRig) -> [String: MolibooRigTransform] {
        Dictionary(rig.bones.map { ($0.id, ($0.rest ?? MolibooRigChannels()).resolved) },
                   uniquingKeysWith: { _, last in last })
    }

    private static func sample(_ keys: [MolibooRig.Clip.Key], at t: Double) -> Double? {
        guard let first = keys.first else { return nil }
        if t <= first.t { return first.v }
        for i in 1..<keys.count where t <= keys[i].t {
            let a = keys[i - 1], b = keys[i], span = b.t - a.t
            // Ease belongs to the key being left, as in the reference.
            return span == 0 ? b.v : a.v + (b.v - a.v) * ease(a.ease, (t - a.t) / span)
        }
        return keys[keys.count - 1].v
    }

    /// Pure evaluation, mirroring `evaluateRig`. Reduce Motion is the
    /// caller's pose choice; the evaluator never silently changes meaning.
    static func evaluate(_ rig: MolibooRig, input: MolibooRigInput = MolibooRigInput()) -> MolibooRigFrame {
        let p = (input.personality ?? MolibooRigPersonalityPatch()).merged(over: rig.personality).clamped
        let rest = restPose(rig)
        var pose = rest
        var slots: [String: String?] = [:]
        for slot in rig.slots ?? [] { slots[slot.id] = .some(slot.defaultPart) }
        let clips = Dictionary((rig.clips ?? []).map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })

        for layer in layers {
            // Slot swaps are discrete, so they are not blended and not decided
            // by caller order (A1 fix): strongest clip in the layer wins.
            var slotCandidates: [String: (weight: Double, clip: String, part: String?)] = [:]
            for item in input.playing {
                guard let clip = clips[item.clip], clip.layer == layer else { continue }
                let weight = clamp(item.weight, 0, 1)
                if weight == 0 { continue }
                var t = item.time
                if clip.tempoScaled == true { t *= p.tempo }
                if clip.loop == true, clip.duration > 0 {
                    t = t.truncatingRemainder(dividingBy: clip.duration)
                    if t < 0 { t += clip.duration }
                } else {
                    t = clamp(t, 0, clip.duration)
                }
                let amp = clip.personalityScaled == true ? p.amplitude : 1
                for track in clip.tracks ?? [] {
                    guard var bone = pose[track.bone], let v = sample(track.keys, at: t) else { continue }
                    if clip.blend == "additive" {
                        bone[track.channel] += v * weight * amp
                    } else if let restBone = rest[track.bone] {
                        let target = restBone[track.channel] + (v - restBone[track.channel]) * amp
                        bone[track.channel] += (target - bone[track.channel]) * weight
                    }
                    pose[track.bone] = bone
                }
                // A half-faded wink is a wink, not a blur. Tie break, pinned
                // with the reference: at equal weight the lexicographically
                // smallest clip id wins, in either playing order.
                if weight >= 0.5 {
                    for track in clip.slotTracks ?? [] {
                        guard let key = track.keys.filter({ $0.t <= t }).last else { continue }
                        let held = slotCandidates[track.slot]
                        if held == nil || weight > held!.weight
                            || (weight == held!.weight && clip.id < held!.clip) {
                            slotCandidates[track.slot] = (weight, clip.id, key.part)
                        }
                    }
                }
            }
            // Later layers still override earlier ones: the contest is inside a layer.
            for (slot, winner) in slotCandidates { slots[slot] = .some(winner.part) }
            if layer == "gaze", let gaze = input.gaze, let rigGaze = rig.gaze {
                let gx = clamp(gaze.x, -1, 1), gy = clamp(gaze.y, -1, 1)
                // A shy being looks less directly; pupils travel further than the face.
                let direct = 1 - p.shyness * 0.35
                for id in rigGaze.pupilBones ?? [] {
                    guard var bone = pose[id] else { continue }
                    bone.x += gx * (rigGaze.maxPupil ?? 0.035) * direct
                    bone.y += gy * (rigGaze.maxPupil ?? 0.035) * 0.8 * direct
                    pose[id] = bone
                }
                if let face = rigGaze.faceBone, var bone = pose[face] {
                    bone.x += gx * (rigGaze.maxFace ?? 0.02) * direct
                    bone.rotationDeg += gx * (rigGaze.maxFaceDeg ?? 4) * direct
                    pose[face] = bone
                }
            }
            if layer == "blink", input.blink > 0, let blink = rig.blink {
                for id in blink.bones ?? [] {
                    guard var bone = pose[id] else { continue }
                    bone.scaleY *= 1 - clamp(input.blink, 0, 1) * (1 - (blink.closedScaleY ?? 0.08))
                    pose[id] = bone
                }
            }
            if layer == "springs" {
                for spring in rig.springs ?? [] {
                    guard let v = input.springOffsets[spring.id], v.isFinite,
                          var bone = pose[spring.bone] else { continue }
                    bone[spring.channel] += clamp(v, -spring.max, spring.max)
                    pose[spring.bone] = bone
                }
            }
        }
        // Joint limits last, always: no clip, spring or personality breaks a joint.
        for bone in rig.bones {
            guard var value = pose[bone.id] else { continue }
            for (channel, range) in bone.limits ?? [:] where range.count == 2 {
                value[channel] = clamp(value[channel], range[0], range[1])
            }
            pose[bone.id] = value
        }
        return MolibooRigFrame(pose: pose, slots: slots,
                               world: worldTransforms(rig, pose: pose), personality: p)
    }

    static func worldTransforms(_ rig: MolibooRig,
                                pose: [String: MolibooRigTransform]) -> [String: MolibooRigTransform] {
        var out: [String: MolibooRigTransform] = [:]
        let byID = Dictionary(rig.bones.map { ($0.id, $0) }, uniquingKeysWith: { _, last in last })
        func resolve(_ id: String, _ seen: Set<String>) -> MolibooRigTransform? {
            if let done = out[id] { return done }
            // The validator refuses cycles; if one reaches here anyway the
            // bone keeps its local transform instead of recursing forever.
            guard let bone = byID[id], let local = pose[id], !seen.contains(id) else { return pose[id] }
            guard let parentID = bone.parent,
                  let parent = resolve(parentID, seen.union([id])) else {
                out[id] = local
                return local
            }
            let rad = parent.rotationDeg * .pi / 180
            let x = local.x * parent.scaleX, y = local.y * parent.scaleY
            let world = MolibooRigTransform(
                x: parent.x + x * cos(rad) - y * sin(rad),
                y: parent.y + x * sin(rad) + y * cos(rad),
                rotationDeg: parent.rotationDeg + local.rotationDeg,
                scaleX: parent.scaleX * local.scaleX, scaleY: parent.scaleY * local.scaleY,
                opacity: parent.opacity * local.opacity)
            out[id] = world
            return world
        }
        for bone in rig.bones { _ = resolve(bone.id, []) }
        return out
    }

    struct SpringState: Equatable, Sendable {
        var value: Double = 0
        var velocity: Double = 0
    }

    /// Semi-implicit spring step with a fixed sub-step, so a 30 Hz and a
    /// 60 Hz surface settle the same way (`stepSprings` in the reference).
    static func stepSprings(_ rig: MolibooRig, state: [String: SpringState] = [:], dt: Double,
                            impulses: [String: Double] = [:],
                            personality: MolibooRigPersonalityPatch? = nil)
        -> (state: [String: SpringState], offsets: [String: Double]) {
        let p = (personality ?? MolibooRigPersonalityPatch()).merged(over: rig.personality).clamped
        var next = state
        var offsets: [String: Double] = [:]
        let bounded = clamp(dt, 0, 0.25)
        let steps = max(1, Int(ceil(bounded / (1.0 / 240))))
        let h = bounded / Double(steps)
        for spring in rig.springs ?? [] {
            var current = next[spring.id] ?? SpringState()
            if let impulse = impulses[spring.id], impulse.isFinite { current.velocity += impulse }
            for _ in 0..<steps {
                current.velocity += (-spring.stiffness * p.recovery * current.value
                    - spring.damping * current.velocity) * h
                current.value = clamp(current.value + current.velocity * h, -spring.max, spring.max)
            }
            next[spring.id] = current
            offsets[spring.id] = current.value
        }
        return (next, offsets)
    }

    /// Which hit region a point (canvas-centre fractions) touches, highest
    /// priority first. Rotation is ignored in v1, as in the reference.
    static func hitTest(_ rig: MolibooRig, world: [String: MolibooRigTransform],
                        point: MolibooRigPoint) -> String? {
        let ordered = (rig.hitRegions ?? []).enumerated().sorted {
            let a = $0.element.priority ?? 0, b = $1.element.priority ?? 0
            return a == b ? $0.offset < $1.offset : a > b
        }
        for entry in ordered {
            let region = entry.element
            guard let w = world[region.bone], region.shape.w > 0, region.shape.h > 0 else { continue }
            let dx = (point.x - (w.x + (region.shape.x ?? 0))) / (region.shape.w / 2)
            let dy = (point.y - (w.y + (region.shape.y ?? 0))) / (region.shape.h / 2)
            let inside = region.shape.type == "rect"
                ? abs(dx) <= 1 && abs(dy) <= 1
                : dx * dx + dy * dy <= 1
            if inside { return region.id }
        }
        return nil
    }

    /// Stable, rounded frame for golden conformance. `floor(v + 0.5)` is
    /// JavaScript `Math.round` (half toward +infinity), not Swift's
    /// half-away-from-zero, and `+ 0` kills -0 exactly as the reference does.
    static func goldenWorld(_ rig: MolibooRig, input: MolibooRigInput)
        -> (slots: [String: String?], world: [String: MolibooRigTransform]) {
        let frame = evaluate(rig, input: input)
        func round(_ v: Double) -> Double { floor(v * 1e6 + 0.5) / 1e6 + 0 }
        var world: [String: MolibooRigTransform] = [:]
        for (id, transform) in frame.world {
            var rounded = MolibooRigTransform()
            for channel in channels { rounded[channel] = round(transform[channel]) }
            world[id] = rounded
        }
        return (frame.slots, world)
    }

    /// DNA scores to bounded motion (`personalityFromDNA`). This derives
    /// motion only: it reads no certificate, invents no identity and no
    /// name, and teasing on/off stays the person's option, not a DNA verdict.
    static func personalityFromDNA(curiosity: Double? = nil, energy: Double? = nil,
                                   sociability: Double? = nil, humour: String? = nil,
                                   patience: String? = nil) -> MolibooRigPersonality {
        func score(_ v: Double?) -> Double {
            guard let v, v.isFinite else { return 0.5 }
            return clamp(v, 0, 100) / 100
        }
        let energy = score(energy), curiosity = score(curiosity), sociability = score(sociability)
        let humourValue = ["playful": 0.85, "witty": 0.65, "dry": 0.35, "gentle": 0.2][humour ?? ""] ?? 0.4
        let patienceValue = ["low": 0.2, "medium": 0.5, "high": 0.85][patience ?? ""] ?? 0.5
        return MolibooRigPersonalityPatch(
            tempo: 0.82 + energy * 0.42,
            amplitude: 0.72 + energy * 0.38 + sociability * 0.12,
            bounce: 0.15 + energy * 0.75,
            blinkInterval: 5.6 - energy * 2.4,
            gazeLag: 0.26 - curiosity * 0.16,
            curiosity: curiosity,
            shyness: clamp(1 - sociability, 0, 1) * 0.8,
            mischief: humourValue * (0.35 + sociability * 0.65),
            recovery: 1.35 - patienceValue * 0.6).clamped
    }
}
