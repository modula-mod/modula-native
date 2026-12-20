import Foundation

// DNA v2 -> clean sprite (2026-12-13). Catalogue ids are NOT visible
// beings: Track A/B neighbours that share a silhouette at sprite sizes
// share one painter, texture/cheek/face-marking/brow wallpaper is dropped,
// and width/height/feature steps are proportions, never counted axes.
// Uniqueness remains the server claim registry (Slice B, pending); nothing
// here makes a birth unique, and no payload without the optional
// silhouette traits is given invented ones — it wears the family default.
//
// v1 decision, conservative: existing beings keep the old rig painter.
// Changing how a born being looks is Andrei's call; DNA and certificates
// are untouched either way.

struct MolibooDNAV2Silhouette: Equatable, Sendable {
    var crest: String?
    var sideID: String?       // ears (cub) / wings (sprite) / side_feature
    var tailTrail: String?
    var featureScaleStep: Int?
}

enum MolibooSpriteAdapter {
    static let crests: [String: String] = [
        "bud_closed": "bud", "bud_opening": "bud", "bud_twin": "bud",
        "sprout_pair": "sprout", "sprout_trio": "sprout", "sprout_tall": "sprout",
        "leaf_pair_low": "sprout", "leaf_pair_swept": "sprout",
        "curl_forward": "curl", "curl_side": "curl", "curl_double": "curl",
        "tuft_three": "tuft", "tuft_fan_five": "tuft", "tuft_mohawk_soft": "tuft",
        "antenna_short": "antenna", "antenna_long": "antenna", "antenna_curled": "antenna",
        "circlet_five": "circlet", "circlet_crown": "circlet",
        "plume_comet": "plume", "plume_upright": "plume", "plume_double": "plume",
        "mote_halo_arc": "halo", "crystal_cluster_soft": "crystal",
    ]
    static let ears: [String: String] = [
        "round_small": "round", "round_classic": "round", "round_large": "round",
        "round_low": "round", "bear_tiny": "round", "wide_set": "round",
        "pointed_short": "tall", "pointed_classic": "tall", "pointed_tall": "tall",
        "pointed_swept": "tall", "long_upright": "tall", "long_outward": "tall",
        "high_set": "tall", "flop_one_fold": "lop", "flop_long": "lop",
        "flop_curly": "lop", "long_tufted": "tufted", "tufted_round": "tufted",
        "tufted_pointed": "tufted", "cheek_muffs": "muffs",
    ]
    static let wings: [String: String] = [
        "petal_small": "petal", "petal_classic": "petal", "petal_grand": "petal",
        "round_moth": "petal", "round_eyespot": "petal", "bell_wings": "petal",
        "double_classic": "double", "double_low": "double", "double_grand": "double",
        "leaf_pair": "double", "leaf_grand": "double",
        "ribbon_short": "ribbon", "ribbon_long": "ribbon", "ribbon_forked": "ribbon",
        "comet_wings": "ribbon", "crescent_up": "crescent",
        "crescent_swept": "crescent", "seed_wings": "crescent",
        "fan_three": "fan", "halo_wings": "fan",
    ]
    static let sideFeatures: [String: String] = [
        "tufts_small": "tufts", "silhouette_deep": "tufts", "petal_cheeks": "tufts",
        "fins_petal": "tufts", "fins_crescent": "tufts", "fins_grand": "tufts",
        "tufts_grand": "frill", "mane_ring": "frill", "mane_half": "frill",
        "gill_frill": "frill", "bell_frill": "frill", "wing_tufts": "frill",
        "side_buns": "orbs", "orbit_petals": "orbs", "mote_pair": "orbs",
        "curls_pair": "streamers", "fins_ribbon": "streamers",
        "tendril_pair": "streamers", "flame_wisps": "streamers",
        "ribbon_wisps": "streamers",
    ]
    static let tails: [String: String] = [
        "pom": "pom", "pom_grand": "pom", "stub": "pom", "seed_fluff": "pom",
        "long_curve": "curl", "long_s": "curl", "curl_comma": "curl",
        "curl_spiral": "curl", "crescent_tail": "curl",
        "plume": "plume", "plume_grand": "plume", "leaf_tail": "plume",
        "bell_skirt": "plume", "glow_wake": "plume",
        "ribbon_single": "ribbon", "ribbon_pair": "ribbon",
        "ribbon_forked": "ribbon", "tendrils_three": "ribbon",
        "tendrils_five": "ribbon", "mote_stream": "motes",
        "mote_orbit": "motes", "orbit_ring": "motes", "comet_trail": "motes",
        "petal_trail": "motes",
    ]

    /// Nil = a present-but-lying silhouette group (unknown id, wings on a
    /// cub, partial Track A set). All-absent is a valid earlier v2 payload.
    static func silhouette(family: String, traits t: MolibooDNAV2Traits)
        -> MolibooDNAV2Silhouette? {
        let aPresent = [t.crest, t.ears, t.wings, t.sideFeature].contains { $0 != nil }
            || t.featureScaleStep != nil
        var out = MolibooDNAV2Silhouette()
        if aPresent {
            guard let crest = t.crest, crests[crest] != nil,
                  let step = t.featureScaleStep, (0...3).contains(step) else { return nil }
            out.crest = crest; out.featureScaleStep = step
            switch family {
            case "cub":
                guard t.wings == nil, t.sideFeature == nil,
                      let id = t.ears, ears[id] != nil else { return nil }
                out.sideID = id
            case "sprite":
                guard t.ears == nil, t.sideFeature == nil,
                      let id = t.wings, wings[id] != nil else { return nil }
                out.sideID = id
            case "puff", "orb", "wisp":
                guard t.ears == nil, t.wings == nil,
                      let id = t.sideFeature, sideFeatures[id] != nil else { return nil }
                out.sideID = id
            default: return nil
            }
        }
        if let tail = t.tailTrail {
            guard tails[tail] != nil else { return nil }
            out.tailTrail = tail
        }
        return out
    }

    static func look(_ id: MolibooDNAV2Identity) -> MolibooSpriteLook {
        let r = id.ramp
        func rgb(_ hex: String, _ fallback: MolibooRGB) -> MolibooRGB {
            MolibooRGB(hex: hex) ?? fallback
        }
        var look = MolibooSpriteLook(
            family: id.family,
            body: rgb(r.mid, MolibooRGB(red: 0.5, green: 0.6, blue: 0.55)),
            accent: rgb(r.accent, MolibooRGB(red: 0.9, green: 0.7, blue: 0.3)),
            cream: rgb(r.belly, MolibooRGB(red: 0.95, green: 0.92, blue: 0.85)),
            outline: rgb(r.outline, MolibooRGB(red: 0.13, green: 0.12, blue: 0.29)))
        // Family defaults for payloads born before silhouette traits.
        look.crest = ["sprite": "antenna", "orb": "tuft", "wisp": "bud",
                      "cub": "tuft"][id.family] ?? "sprout"
        look.side = ["cub": "round", "sprite": "double"][id.family] ?? "tufts"
        if let c = id.silhouette.crest { look.crest = crests[c] ?? look.crest }
        if let s = id.silhouette.sideID {
            look.side = (id.family == "cub" ? ears[s]
                         : id.family == "sprite" ? wings[s] : sideFeatures[s]) ?? look.side
        }
        if let t = id.silhouette.tailTrail { look.tail = tails[t] ?? look.tail }
        look.featureScale = [0.88, 0.96, 1.04, 1.12][id.silhouette.featureScaleStep ?? 1]
            / 0.96
        // Shape proportions + steps, bounded; the face never scales.
        look.bodyWidth = min(0.74, max(0.54,
            0.64 * id.shape.w + Double(id.widthStep) * 0.018))
        look.bodyHeight = min(0.76, max(0.58,
            0.68 * id.shape.h / 0.92 + Double(id.heightStep) * 0.018))
        look.faceOffset = min(0.04, max(-0.06, id.shape.faceY + 0.07))
        look.eyeClass = switch id.eye.coarse {
        case "small": "small"
        case "lidded": "lidded"
        case "large", "lashed", "iris": "large"
        default: "round"          // tall/wide/slanted/pointed collapse here
        }
        look.mouthClass = switch id.mouth.coarse {
        case "omega": "cat"
        case "open", "tooth": "open"
        case "dot", "flat": "small"
        default: "smile"
        }
        look.marking = switch id.pattern {
        case "plain_belly", "muzzle_belly", "ombre", "tips", "socks": "clean"
        case "glyph_scatter", "glyph_arc", "glyph_medallion", "forehead_mark",
             "constellation": "glyph"
        case "large_spots", "dapple", "speckle_dust", "side_patches",
             "single_patch", "belly_spots": "spots"
        default: "stripe"  // cap/hood/saddle/stripes/chevrons/rows/bands/...
        }
        return look
    }

    /// Visible tuple space from the PAINTERS, before server constraints
    /// (loudness, incompatibilities, near-duplicate distance) and before
    /// any claim registry. Body shapes count 4 per family, not 5: one pair
    /// in every family differs mainly in edge detail this language drops,
    /// and steps can close the remaining gap. Steps, texture, cheeks,
    /// face marking, brow, motif and posture count zero. This is a ceiling
    /// for complete payloads at stage size, not 32pt distinguishability
    /// and never a uniqueness claim.
    static func visibleSpace(family: String, completeSilhouette: Bool) -> Int {
        let side = ["cub", "sprite"].contains(family) ? 5 : 4
        let silhouette = completeSilhouette ? 9 * side * 5 : 1
        // 4 shapes x 28 ramps x 4 markings x 4 eyes x 4 mouths
        return silhouette * 4 * MolibooDNAV2Catalogue.ramps.count * 4 * 4 * 4
    }

    // MARK: - Stage state, from the shipped behaviour plan only

    /// No second policy and no invented signal: review needs the real
    /// working signal, waiting is blocked, sleep is quiet/dozing/sleepy.
    /// `failed` is routed only from the real failed signal (the chat
    /// phase actually failed); unavailable stays waiting. Wave is the
    /// stage's one greeting reaction, not a plan state.
    static func state(plan: AliveMolibooPlan, signal: AliveMolibooSignal,
                      dozing: Bool) -> MolibooSpriteState {
        if dozing { return .sleep }
        if signal.isReal {
            switch signal {
            case .quietHours: return .sleep
            case .working: return .review
            case .blocked: return .waiting
            case .failed: return .failed
            case .milestone: return .happy
            case .none: break
            }
        }
        let clips = plan.clipIDs
        if clips.contains("sleepy") { return .sleep }
        if clips.first == "walk" || clips.first == "run" { return .run }
        if clips.first == "jump" { return clips.contains("laugh") ? .happy : .jump }
        if clips.contains("proud") { return .proud }
        if clips.contains("tease") { return .tease }
        if clips.contains("laugh") { return .happy }
        return .idle
    }

    /// The stage's one state decision. A real milestone celebrates once,
    /// then is present — never looping happy. The fences outrank the
    /// celebration: a blank milestone id is not a real signal and falls
    /// through to the plan, and a dozing being stays asleep.
    static func stageState(plan: AliveMolibooPlan, signal: AliveMolibooSignal,
                           dozing: Bool, milestoneElapsed: TimeInterval)
        -> MolibooSpriteState {
        let base = state(plan: plan, signal: signal, dozing: dozing)
        guard !dozing, signal.isReal, case .milestone = signal else { return base }
        return milestoneElapsed < 1.7 ? .celebrate : .idle
    }
}
