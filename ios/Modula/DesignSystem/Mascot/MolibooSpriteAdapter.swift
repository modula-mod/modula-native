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
        // Deterministic unique character styling derived from real DNA fields
        let seed = deterministicHash(
            "\(id.family)|\(id.shape.id)|\(id.eye.id)|\(id.mouth.id)|\(id.pattern)|\(id.cheek)|\(id.motif)|\(id.ramp.mid)"
        )
        let bodyVariants: [String] = switch id.family {
        case "puff": ["cloud", "mochi", "plush"]
        case "wisp": ["spirit", "sprout", "crystal"]
        case "orb": ["pebble", "mochi", "crystal"]
        case "sprite": ["sprout", "acorn", "crystal"]
        default: ["plush", "acorn", "mochi", "pebble"]
        }
        look.bodyVariant = bodyVariants[Int(seed % UInt64(bodyVariants.count))]

        let handStyles: [String] = switch id.family {
        case "wisp", "orb": ["spirit", "starCuffs", "leafy"]
        case "sprite": ["leafy", "starCuffs", "spirit", "mittens"]
        case "puff": ["mittens", "paws", "sleeves", "starCuffs"]
        default: ["paws", "mittens", "sleeves", "starCuffs"]
        }
        look.handStyle = handStyles[Int((seed >> 5) % UInt64(handStyles.count))]

        let eyeStyles: [String] = switch look.eyeClass {
        case "lidded": ["sleepyCrescent", "catCurious", "almondGentle"]
        case "large": ["starryWide", "sparkleOval", "buttonBright"]
        case "small": ["buttonBright", "catCurious", "sparkleOval"]
        default: ["sparkleOval", "starryWide", "almondGentle", "catCurious"]
        }
        look.eyeStyle = eyeStyles[Int((seed >> 11) % UInt64(eyeStyles.count))]

        let cheekStyles = ["roseGlow", "freckles", "starFreckles", "warmStripes"]
        look.cheekStyle = cheekStyles[Int((seed >> 17) % UInt64(cheekStyles.count))]

        let extraMarkings: [String] = switch id.pattern {
        case "ombre", "tips": ["ombreCrown"]
        case "constellation", "glyph_scatter", "glyph_arc": ["constellation", "foreheadStar"]
        case "forehead_mark", "glyph_medallion": ["foreheadStar", "bellyCrescent"]
        case "plain_belly", "muzzle_belly": ["bellyCrescent", "ombreCrown", "clean"]
        default: [look.marking, "bellyCrescent", "foreheadStar"]
        }
        look.markingStyle = extraMarkings[Int((seed >> 23) % UInt64(extraMarkings.count))]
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


// MARK: - Deterministic DNA Hash & Trait Inspector Summary

extension MolibooSpriteAdapter {
    /// FNV-1a 64-bit deterministic hash so every born Moliboo keeps the exact
    /// same unique body, hand, eye, cheek, and marking traits across launches.
    static func deterministicHash(_ input: String) -> UInt64 {
        var hash: UInt64 = 14695981039346656037
        for byte in input.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1099511628211
        }
        return hash
    }

    struct DNATraitItem: Identifiable, Equatable, Sendable {
        let id: String
        let category: String
        let value: String
        let symbol: String
    }

    /// Human-readable unique visual traits for the DNA / Lineage Trait Inspector,
    /// derived strictly from the companion's real server DNA.
    static func traitItems(for dna: MolibooGenesisDNA?) -> [DNATraitItem] {
        guard let dna else { return [] }
        if let figure = AliveMolibooResidentFigure.resolve(dna: dna),
           let identity = figure.style.identity {
            let look = self.look(identity)
            return [
                DNATraitItem(id: "body", category: "Body Shape", value: prettyBody(look.bodyVariant), symbol: "sparkles.rectangle.stack.fill"),
                DNATraitItem(id: "hands", category: "Hands & Limbs", value: prettyHand(look.handStyle), symbol: "hand.raised.fill"),
                DNATraitItem(id: "eyes", category: "Eyes", value: prettyEye(look.eyeStyle), symbol: "eye.fill"),
                DNATraitItem(id: "mouth", category: "Expression", value: prettyMouth(look.mouthClass), symbol: "face.smiling.fill"),
                DNATraitItem(id: "cheeks", category: "Cheeks", value: prettyCheek(look.cheekStyle), symbol: "heart.circle.fill"),
                DNATraitItem(id: "crest", category: "Crown & Ears", value: "\(look.crest.capitalized) · \(look.side.capitalized)", symbol: "crown.fill"),
                DNATraitItem(id: "marking", category: "Coat Marking", value: prettyMarking(look.markingStyle), symbol: "star.fill"),
                DNATraitItem(id: "tail", category: "Tail & Trail", value: look.tail.capitalized, symbol: "wind"),
            ]
        }
        var items: [DNATraitItem] = []
        if let body = dna.body { items.append(DNATraitItem(id: "body", category: "Body", value: body.capitalized, symbol: "sparkles.rectangle.stack.fill")) }
        if let sil = dna.silhouette { items.append(DNATraitItem(id: "sil", category: "Silhouette", value: sil.capitalized, symbol: "circle.hexagongrid.fill")) }
        if let eyes = dna.eyes { items.append(DNATraitItem(id: "eyes", category: "Eyes", value: eyes.capitalized, symbol: "eye.fill")) }
        if let humour = dna.humour { items.append(DNATraitItem(id: "humour", category: "Temperament", value: humour.capitalized, symbol: "heart.fill")) }
        return items
    }

    private static func prettyBody(_ raw: String) -> String {
        switch raw {
        case "plush": "Plush Pear"
        case "cloud": "Cloud Puff"
        case "mochi": "Star-Cheek Mochi"
        case "sprout": "Tall Sprout"
        case "acorn": "Cozy Acorn"
        case "spirit": "Floating Spirit"
        case "crystal": "Crystal Critter"
        case "pebble": "Round Pebble"
        default: raw.capitalized
        }
    }

    private static func prettyHand(_ raw: String) -> String {
        switch raw {
        case "paws": "Toe-Bean Paws"
        case "mittens": "Plush Mittens"
        case "spirit": "Spirit Hands"
        case "leafy": "Leafy Nubs"
        case "starCuffs": "Star-Tipped Cuffs"
        case "sleeves": "Cozy Sleeves"
        default: raw.capitalized
        }
    }

    private static func prettyEye(_ raw: String) -> String {
        switch raw {
        case "sparkleOval": "Sparkle Oval"
        case "starryWide": "Starry Wide"
        case "catCurious": "Curious Cat"
        case "sleepyCrescent": "Sleepy Crescent"
        case "buttonBright": "Button Bright"
        case "almondGentle": "Gentle Almond"
        default: raw.capitalized
        }
    }

    private static func prettyMouth(_ raw: String) -> String {
        switch raw {
        case "cat": "Cat Smile (:3)"
        case "open": "Joyful Grin"
        case "small": "Curious o"
        default: "Cozy Smile"
        }
    }

    private static func prettyCheek(_ raw: String) -> String {
        switch raw {
        case "roseGlow": "Soft Rose Glow"
        case "freckles": "Warm Freckles"
        case "starFreckles": "Star Freckles"
        case "warmStripes": "Whisker Stripes"
        default: raw.capitalized
        }
    }

    private static func prettyMarking(_ raw: String) -> String {
        switch raw {
        case "bellyCrescent": "Belly Crescent"
        case "foreheadStar": "Forehead Star"
        case "constellation": "Constellation Speckles"
        case "ombreCrown": "Pastel Ombré"
        case "glyph": "Lineage Glyph"
        case "spots": "Soft Spots"
        case "stripe": "Crown Stripe"
        default: "Pure Coat"
        }
    }
}
