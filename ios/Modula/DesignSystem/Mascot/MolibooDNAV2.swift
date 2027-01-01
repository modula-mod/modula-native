import SwiftUI

// Moliboo DNA v2 native generator slice (2026-12-13): faces, bodies and
// surface. The client paints only traits the server sent; it never derives
// identity from a seed, invents a trait, or re-rolls a being. Absent,
// incomplete or unknown v2 traits return nil here and the caller keeps the
// exact legacy v1 path. Uniqueness is a server claim (Slice B), never this
// catalogue: no birth is made unique by rendering code.
//
// Honest scope of this slice: 25 body shapes, 24 eye sets, 24 mouths,
// 18 cheeks, 12 face markings, 10 expression brows, 26 patterns, 28 ramps,
// 22 textures (family-legal subsets), 12 postures and 6 motifs. Crest, ear,
// wing, tail/trail, arm and leg trait catalogues, and motion signatures,
// are not in this slice and are not claimed; those parts keep the existing
// family-true rig furniture. Canvas vector, not watercolour.

/// Raw v2 traits exactly as decoded from `appearance.traits`.
struct MolibooDNAV2Traits: Codable, Equatable, Sendable {
    var motif: String?
    var bodyShape: String?
    var widthStep: Int?
    var heightStep: Int?
    var eyeSet: String?
    var mouthSet: String?
    var cheekSet: String?
    var faceMarking: String?
    var browStyle: String?
    var ramp: String?
    var pattern: String?
    var texture: String?
    var posture: String?
    // Optional Track A/B silhouette traits (2026-12-13 sprite adapter).
    // Absent on earlier v2 payloads; never invented client-side.
    var crest: String? = nil
    var ears: String? = nil
    var wings: String? = nil
    var sideFeature: String? = nil
    var tailTrail: String? = nil
    var featureScaleStep: Int? = nil
}

/// A validated v2 identity: every id resolved in the one catalogue below.
struct MolibooDNAV2Identity: Equatable, Sendable {
    var family: String
    var motif: String
    var shape: MolibooDNAV2Catalogue.BodyShapeSpec
    var widthStep: Int
    var heightStep: Int
    var eye: MolibooDNAV2Catalogue.EyeSpec
    var mouth: MolibooDNAV2Catalogue.MouthSpec
    var cheek: String
    var faceMarking: String
    var brow: String
    var ramp: MolibooDNAV2Catalogue.RampSpec
    var pattern: String
    var texture: String
    var posture: MolibooDNAV2Catalogue.PostureSpec
    var silhouette = MolibooDNAV2Silhouette()
    /// Face bones move a little with the shape; the face never stretches.
    var faceDY: Double { shape.faceY + 0.04 }

    static func resolve(family: String, traits: MolibooDNAV2Traits?) -> MolibooDNAV2Identity? {
        guard let t = traits,
              let motif = t.motif, MolibooDNAV2Catalogue.motifs.contains(motif),
              let shape = MolibooDNAV2Catalogue.bodyShapes.first(where: { $0.id == t.bodyShape }),
              shape.family == family,
              let ws = t.widthStep, (-2...2).contains(ws),
              let hs = t.heightStep, (-2...2).contains(hs),
              let eye = MolibooDNAV2Catalogue.eyes.first(where: { $0.id == t.eyeSet }),
              let mouth = MolibooDNAV2Catalogue.mouths.first(where: { $0.id == t.mouthSet }),
              let cheek = t.cheekSet, MolibooDNAV2Catalogue.cheeks.contains { $0.id == cheek },
              let marking = t.faceMarking, MolibooDNAV2Catalogue.faceMarkings.contains { $0.id == marking },
              let brow = t.browStyle, MolibooDNAV2Catalogue.brows.contains(brow),
              let ramp = MolibooDNAV2Catalogue.ramps.first(where: { $0.id == t.ramp }),
              let pattern = t.pattern, MolibooDNAV2Catalogue.patterns.contains(pattern),
              let texture = t.texture,
              MolibooDNAV2Catalogue.textures.contains(where: { $0.id == texture && $0.families.contains(family) }),
              let posture = MolibooDNAV2Catalogue.postures.first(where: { $0.id == t.posture })
        else { return nil }
        // Short incompatibility list from the surface spec.
        if texture == "crystal", ["dapple", "speckle_dust"].contains(pattern) { return nil }
        if texture == "long_tuft", pattern == "scallop_rows" { return nil }
        if texture == "bubble_glass", ["charcoal_plum", "midnight_teal", "deep_tide"].contains(ramp.id) { return nil }
        guard let silhouette = MolibooSpriteAdapter.silhouette(family: family, traits: t)
        else { return nil }
        var identity = MolibooDNAV2Identity(family: family, motif: motif, shape: shape, widthStep: ws, heightStep: hs,
                     eye: eye, mouth: mouth, cheek: cheek, faceMarking: marking, brow: brow,
                     ramp: ramp, pattern: pattern, texture: texture, posture: posture)
        identity.silhouette = silhouette
        return identity
    }

    /// Face loudness budget: at most one hero and at most two detailed.
    var faceIsLegal: Bool {
        let levels = [eye.loudness, mouth.loudness,
                      MolibooDNAV2Catalogue.cheeks.first { $0.id == cheek }?.loudness ?? 0,
                      MolibooDNAV2Catalogue.faceMarkings.first { $0.id == faceMarking }?.loudness ?? 0]
        return levels.filter { $0 == 2 }.count <= 1 && levels.filter { $0 >= 1 }.count <= 2
    }
}

/// The one catalogue table read by decoder validation, tests and the
/// actual-code sheet harness. Geometry starts from GENERATOR-FACES /
/// GENERATOR-BODIES / GENERATOR-SURFACE (2026-12-13).
enum MolibooDNAV2Catalogue {
    struct EyeSpec: Equatable, Sendable {
        var id: String; var w: Double; var h: Double; var fullTop: Double; var fullBottom: Double
        var peakX: Double; var innerY: Double; var outerY: Double; var lid: Double; var lidLine: Double
        var lidSag: Double; var lash: String; var iris: Double; var irisY: Double; var pupil: Double
        var pupilAspect: Double; var sclera: Int; var coarse: String; var loudness: Int
    }
    struct MouthSpec: Equatable, Sendable {
        var id: String; var primitive: String; var w: Double; var h: Double; var line: Double
        var corner: Double; var fullness: Double; var asymmetry: Double; var coarse: String; var loudness: Int
    }
    struct BodyShapeSpec: Equatable, Sendable {
        var id: String; var family: String; var w: Double; var h: Double; var cheekY: Double
        var bulge: Double; var jaw: Double; var crown: Double; var base: Double; var faceY: Double; var edge: String
    }
    struct RampSpec: Equatable, Sendable {
        var id: String; var light: String; var mid: String; var shade: String; var outline: String
        var belly: String; var accent: String; var marking: String
    }
    struct TextureSpec: Equatable, Sendable { var id: String; var families: [String] }
    struct LoudSpec: Equatable, Sendable { var id: String; var loudness: Int }
    struct PostureSpec: Equatable, Sendable {
        var id: String; var tilt: Double; var scaleX: Double; var scaleY: Double; var dy: Double
    }

    static let motifs = ["petal", "droplet", "pebble", "crescent", "sprout", "ribbon"]
    static let cheeks: [LoudSpec] = [
        .init(id: "cheek_01_soft_round", loudness: 0), .init(id: "cheek_02_wide_oval", loudness: 0),
        .init(id: "cheek_03_high_apple", loudness: 0), .init(id: "cheek_04_low_crescent", loudness: 0),
        .init(id: "cheek_05_two_lobe", loudness: 1), .init(id: "cheek_06_bridge_band", loudness: 1),
        .init(id: "cheek_07_freckle_trio", loudness: 1), .init(id: "cheek_08_bridge_freckles", loudness: 1),
        .init(id: "cheek_09_hatch", loudness: 1), .init(id: "cheek_10_beauty_mark", loudness: 1),
        .init(id: "cheek_11_twin_dots", loudness: 0), .init(id: "cheek_12_motif_glyph", loudness: 2),
        .init(id: "cheek_13_tuft_shade", loudness: 1), .init(id: "cheek_14_under_eye", loudness: 0),
        .init(id: "cheek_15_diffuse", loudness: 0), .init(id: "cheek_16_seed", loudness: 0),
        .init(id: "cheek_17_stripe_pair", loudness: 2), .init(id: "cheek_18_bare", loudness: 0)]
    static let faceMarkings: [LoudSpec] = [
        .init(id: "face_01_clean", loudness: 0), .init(id: "face_02_cream_muzzle", loudness: 1),
        .init(id: "face_03_cream_heart", loudness: 2), .init(id: "face_04_chin_bib", loudness: 0),
        .init(id: "face_05_forehead_cap", loudness: 1), .init(id: "face_06_forehead_glyph", loudness: 2),
        .init(id: "face_07_forehead_trio", loudness: 0), .init(id: "face_08_brow_spots", loudness: 1),
        .init(id: "face_09_constellation", loudness: 2), .init(id: "face_10_temple_crescents", loudness: 1),
        .init(id: "face_11_crown_stripe", loudness: 1), .init(id: "face_12_scallop_edge", loudness: 1)]
    /// Expression only; never rest furniture, never a visible-distance axis.
    static let brows = ["brow_01_short_dash", "brow_02_long_arc", "brow_03_comma", "brow_04_level",
                        "brow_05_peaked", "brow_06_high_arc", "brow_07_low_soft", "brow_08_tapered_flick",
                        "brow_09_dot_brow", "brow_10_tufted"]
    /// Twelve, not twenty: mirror copies and 2-degree steps are not beings.
    static let postures: [PostureSpec] = [
        .init(id: "attentive", tilt: 0, scaleX: 1, scaleY: 1, dy: 0),
        .init(id: "settled", tilt: 0, scaleX: 1.03, scaleY: 0.97, dy: 0.015),
        .init(id: "perky", tilt: 0, scaleX: 0.99, scaleY: 1.03, dy: -0.03),
        .init(id: "curious", tilt: 5, scaleX: 1, scaleY: 1.01, dy: -0.01),
        .init(id: "shy_tuck", tilt: -3, scaleX: 1.01, scaleY: 0.98, dy: 0.012),
        .init(id: "proud", tilt: 0, scaleX: 1.01, scaleY: 1.025, dy: -0.018),
        .init(id: "sleepy_lean", tilt: 6, scaleX: 1.02, scaleY: 0.97, dy: 0.02),
        .init(id: "playful_ready", tilt: -4, scaleX: 1.04, scaleY: 0.96, dy: 0.02),
        .init(id: "tall_stretch", tilt: 0, scaleX: 0.97, scaleY: 1.05, dy: -0.025),
        .init(id: "round_huddle", tilt: 0, scaleX: 1.05, scaleY: 0.95, dy: 0.025),
        .init(id: "drifter", tilt: -5, scaleX: 1, scaleY: 1.01, dy: -0.02),
        .init(id: "side_sit", tilt: 3.5, scaleX: 1.025, scaleY: 0.98, dy: 0.012)]

    static let eyes: [EyeSpec] = [
        .init(id: "eye_01_classic_bead", w: 0.165, h: 0.195, fullTop: 0.88, fullBottom: 0.92, peakX: 0, innerY: 0.05, outerY: 0.05, lid: 0.16, lidLine: 0.012, lidSag: 0.06, lash: "", iris: 0.78, irisY: 0.008, pupil: 0.54, pupilAspect: 1.0, sclera: 0, coarse: "round", loudness: 0),
        .init(id: "eye_02_tall_oval", w: 0.150, h: 0.235, fullTop: 0.82, fullBottom: 0.86, peakX: 0, innerY: 0, outerY: 0, lid: 0.14, lidLine: 0.011, lidSag: 0.04, lash: "", iris: 0.76, irisY: 0.010, pupil: 0.52, pupilAspect: 1.05, sclera: 0, coarse: "tall", loudness: 0),
        .init(id: "eye_03_wide_almond", w: 0.195, h: 0.145, fullTop: 0.78, fullBottom: 0.84, peakX: 0.05, innerY: 0.10, outerY: -0.05, lid: 0.18, lidLine: 0.012, lidSag: 0.08, lash: "", iris: 0.66, irisY: 0.004, pupil: 0.55, pupilAspect: 0.95, sclera: 1, coarse: "wide", loudness: 0),
        .init(id: "eye_04_bottom_egg", w: 0.165, h: 0.215, fullTop: 0.55, fullBottom: 0.95, peakX: 0, innerY: 0.15, outerY: 0.15, lid: 0.12, lidLine: 0.011, lidSag: 0.03, lash: "", iris: 0.80, irisY: 0.018, pupil: 0.52, pupilAspect: 1.0, sclera: 0, coarse: "tall", loudness: 0),
        .init(id: "eye_05_top_pear", w: 0.175, h: 0.205, fullTop: 0.95, fullBottom: 0.58, peakX: 0, innerY: -0.10, outerY: -0.10, lid: 0.20, lidLine: 0.013, lidSag: 0.06, lash: "", iris: 0.74, irisY: -0.004, pupil: 0.54, pupilAspect: 1.0, sclera: 0, coarse: "round", loudness: 0),
        .init(id: "eye_06_button", w: 0.135, h: 0.155, fullTop: 0.90, fullBottom: 0.92, peakX: 0, innerY: 0, outerY: 0, lid: 0.10, lidLine: 0.010, lidSag: 0.03, lash: "", iris: 0.88, irisY: 0.006, pupil: 0.62, pupilAspect: 1.0, sclera: 0, coarse: "small", loudness: 0),
        .init(id: "eye_07_grand", w: 0.190, h: 0.230, fullTop: 0.90, fullBottom: 0.94, peakX: 0, innerY: 0.05, outerY: 0.05, lid: 0.18, lidLine: 0.014, lidSag: 0.07, lash: "", iris: 0.80, irisY: 0.010, pupil: 0.50, pupilAspect: 1.0, sclera: 1, coarse: "large", loudness: 1),
        .init(id: "eye_08_seed", w: 0.118, h: 0.190, fullTop: 0.72, fullBottom: 0.78, peakX: 0, innerY: 0, outerY: 0, lid: 0.12, lidLine: 0.010, lidSag: 0.03, lash: "", iris: 0.86, irisY: 0.008, pupil: 0.58, pupilAspect: 1.15, sclera: 0, coarse: "small", loudness: 0),
        .init(id: "eye_09_crescent_lid", w: 0.180, h: 0.190, fullTop: 0.88, fullBottom: 0.95, peakX: 0, innerY: 0.10, outerY: 0.10, lid: 0.34, lidLine: 0.016, lidSag: 0.16, lash: "", iris: 0.76, irisY: 0.020, pupil: 0.52, pupilAspect: 1.0, sclera: 0, coarse: "lidded", loudness: 1),
        .init(id: "eye_10_sleepy_lid", w: 0.175, h: 0.170, fullTop: 0.86, fullBottom: 0.90, peakX: 0, innerY: 0.08, outerY: 0.08, lid: 0.40, lidLine: 0.014, lidSag: 0.02, lash: "", iris: 0.74, irisY: 0.022, pupil: 0.54, pupilAspect: 1.0, sclera: 0, coarse: "lidded", loudness: 1),
        .init(id: "eye_11_flat_top", w: 0.180, h: 0.175, fullTop: 0.96, fullBottom: 0.88, peakX: 0, innerY: -0.25, outerY: -0.25, lid: 0.26, lidLine: 0.015, lidSag: 0, lash: "", iris: 0.70, irisY: 0.012, pupil: 0.54, pupilAspect: 1.0, sclera: 1, coarse: "lidded", loudness: 0),
        .init(id: "eye_12_hooded", w: 0.175, h: 0.185, fullTop: 0.88, fullBottom: 0.90, peakX: 0.04, innerY: 0.05, outerY: 0, lid: 0.28, lidLine: 0.015, lidSag: 0.10, lash: "", iris: 0.72, irisY: 0.014, pupil: 0.52, pupilAspect: 1.0, sclera: 1, coarse: "lidded", loudness: 1),
        .init(id: "eye_13_upturned", w: 0.185, h: 0.165, fullTop: 0.80, fullBottom: 0.88, peakX: 0.08, innerY: 0.22, outerY: -0.30, lid: 0.18, lidLine: 0.013, lidSag: 0.05, lash: "", iris: 0.70, irisY: 0.006, pupil: 0.54, pupilAspect: 1.0, sclera: 1, coarse: "slanted", loudness: 0),
        .init(id: "eye_14_gentle_droop", w: 0.180, h: 0.180, fullTop: 0.84, fullBottom: 0.90, peakX: -0.05, innerY: -0.12, outerY: 0.26, lid: 0.22, lidLine: 0.013, lidSag: 0.12, lash: "", iris: 0.74, irisY: 0.012, pupil: 0.54, pupilAspect: 1.0, sclera: 0, coarse: "slanted", loudness: 0),
        .init(id: "eye_15_petal", w: 0.190, h: 0.175, fullTop: 0.74, fullBottom: 0.90, peakX: 0.14, innerY: 0.05, outerY: 0.05, lid: 0.18, lidLine: 0.012, lidSag: 0.06, lash: "", iris: 0.68, irisY: 0.008, pupil: 0.52, pupilAspect: 1.0, sclera: 1, coarse: "pointed", loudness: 1),
        .init(id: "eye_16_teardrop", w: 0.165, h: 0.215, fullTop: 0.58, fullBottom: 0.92, peakX: 0.16, innerY: 0.18, outerY: -0.05, lid: 0.14, lidLine: 0.011, lidSag: 0.04, lash: "", iris: 0.78, irisY: 0.018, pupil: 0.52, pupilAspect: 1.05, sclera: 0, coarse: "pointed", loudness: 1),
        .init(id: "eye_17_pebble", w: 0.175, h: 0.185, fullTop: 0.97, fullBottom: 0.97, peakX: 0, innerY: 0, outerY: 0, lid: 0.16, lidLine: 0.013, lidSag: 0.03, lash: "", iris: 0.74, irisY: 0.008, pupil: 0.54, pupilAspect: 1.0, sclera: 0, coarse: "round", loudness: 0),
        .init(id: "eye_18_outer_flick", w: 0.190, h: 0.160, fullTop: 0.78, fullBottom: 0.86, peakX: 0.06, innerY: 0.12, outerY: -0.12, lid: 0.20, lidLine: 0.014, lidSag: 0.06, lash: "F1", iris: 0.68, irisY: 0.006, pupil: 0.54, pupilAspect: 1.0, sclera: 1, coarse: "lashed", loudness: 1),
        .init(id: "eye_19_twin_lash", w: 0.165, h: 0.210, fullTop: 0.86, fullBottom: 0.92, peakX: 0, innerY: 0.05, outerY: 0.05, lid: 0.18, lidLine: 0.013, lidSag: 0.07, lash: "T2", iris: 0.76, irisY: 0.010, pupil: 0.52, pupilAspect: 1.0, sclera: 0, coarse: "lashed", loudness: 1),
        .init(id: "eye_20_lower_lash", w: 0.190, h: 0.160, fullTop: 0.84, fullBottom: 0.80, peakX: 0, innerY: 0.05, outerY: 0.05, lid: 0.24, lidLine: 0.013, lidSag: 0.10, lash: "B2", iris: 0.70, irisY: 0.010, pupil: 0.54, pupilAspect: 1.0, sclera: 1, coarse: "lashed", loudness: 1),
        .init(id: "eye_21_ring_iris", w: 0.185, h: 0.200, fullTop: 0.88, fullBottom: 0.90, peakX: 0, innerY: 0.05, outerY: 0.05, lid: 0.16, lidLine: 0.012, lidSag: 0.05, lash: "", iris: 0.66, irisY: 0.006, pupil: 0.38, pupilAspect: 1.0, sclera: 2, coarse: "iris", loudness: 1),
        .init(id: "eye_22_deep_bead", w: 0.160, h: 0.200, fullTop: 0.88, fullBottom: 0.92, peakX: 0, innerY: 0.05, outerY: 0.05, lid: 0.14, lidLine: 0.012, lidSag: 0.05, lash: "", iris: 0.96, irisY: 0.034, pupil: 0.72, pupilAspect: 1.0, sclera: 0, coarse: "round", loudness: 0),
        .init(id: "eye_23_oval_pupil", w: 0.180, h: 0.210, fullTop: 0.86, fullBottom: 0.92, peakX: 0, innerY: 0.05, outerY: 0.05, lid: 0.18, lidLine: 0.013, lidSag: 0.06, lash: "", iris: 0.82, irisY: 0.010, pupil: 0.46, pupilAspect: 1.35, sclera: 1, coarse: "iris", loudness: 1),
        .init(id: "eye_24_sparkle", w: 0.185, h: 0.205, fullTop: 0.90, fullBottom: 0.94, peakX: 0, innerY: 0.05, outerY: 0.05, lid: 0.15, lidLine: 0.012, lidSag: 0.05, lash: "", iris: 0.78, irisY: 0.010, pupil: 0.48, pupilAspect: 1.0, sclera: 1, coarse: "large", loudness: 2),
    ]
    static let mouths: [MouthSpec] = [
        .init(id: "mouth_01_seed", primitive: "A", w: 0.085, h: 0.035, line: 0.011, corner: 0.010, fullness: 0.7, asymmetry: 0, coarse: "small_arc", loudness: 0),
        .init(id: "mouth_02_classic", primitive: "A", w: 0.128, h: 0.055, line: 0.012, corner: 0.014, fullness: 0.8, asymmetry: 0, coarse: "small_arc", loudness: 0),
        .init(id: "mouth_03_wide_shallow", primitive: "A", w: 0.188, h: 0.045, line: 0.011, corner: 0.018, fullness: 0.45, asymmetry: 0, coarse: "wide_arc", loudness: 0),
        .init(id: "mouth_04_deep_bowl", primitive: "A", w: 0.135, h: 0.088, line: 0.013, corner: 0.010, fullness: 1.0, asymmetry: 0, coarse: "wide_arc", loudness: 0),
        .init(id: "mouth_05_dot", primitive: "F", w: 0.036, h: 0.046, line: 0.011, corner: 0, fullness: 0.8, asymmetry: 0, coarse: "dot", loudness: 0),
        .init(id: "mouth_06_tiny_o", primitive: "O", w: 0.056, h: 0.072, line: 0.010, corner: 0, fullness: 0.8, asymmetry: 0, coarse: "dot", loudness: 0),
        .init(id: "mouth_07_wonder", primitive: "O", w: 0.088, h: 0.108, line: 0.011, corner: 0, fullness: 0.8, asymmetry: 0, coarse: "open", loudness: 1),
        .init(id: "mouth_08_cat_omega", primitive: "W", w: 0.118, h: 0.056, line: 0.011, corner: 0.012, fullness: 0.8, asymmetry: 0, coarse: "omega", loudness: 0),
        .init(id: "mouth_09_omega_wide", primitive: "W", w: 0.172, h: 0.072, line: 0.012, corner: 0.016, fullness: 0.95, asymmetry: 0, coarse: "omega", loudness: 1),
        .init(id: "mouth_10_flat_content", primitive: "L", w: 0.122, h: 0.022, line: 0.011, corner: 0.012, fullness: 0.25, asymmetry: 0, coarse: "flat", loudness: 0),
        .init(id: "mouth_11_wavy", primitive: "V", w: 0.142, h: 0.042, line: 0.010, corner: 0.006, fullness: 0.6, asymmetry: 0, coarse: "flat", loudness: 1),
        .init(id: "mouth_12_side_smile", primitive: "A", w: 0.142, h: 0.062, line: 0.012, corner: 0.008, fullness: 0.8, asymmetry: 0.026, coarse: "wide_arc", loudness: 1),
        .init(id: "mouth_13_dimple", primitive: "A", w: 0.150, h: 0.060, line: 0.011, corner: 0.014, fullness: 0.8, asymmetry: 0, coarse: "wide_arc", loudness: 1),
        .init(id: "mouth_14_philtrum", primitive: "A", w: 0.126, h: 0.066, line: 0.011, corner: 0.012, fullness: 0.85, asymmetry: 0, coarse: "small_arc", loudness: 1),
        .init(id: "mouth_15_heart_lip", primitive: "O", w: 0.112, h: 0.072, line: 0.010, corner: 0.010, fullness: 0.9, asymmetry: 0, coarse: "open", loudness: 1),
        .init(id: "mouth_16_lower_lip", primitive: "A", w: 0.092, h: 0.058, line: 0.011, corner: 0.008, fullness: 0.7, asymmetry: 0, coarse: "small_arc", loudness: 0),
        .init(id: "mouth_17_open_d", primitive: "O", w: 0.138, h: 0.096, line: 0.011, corner: 0.012, fullness: 0.9, asymmetry: 0, coarse: "open", loudness: 1),
        .init(id: "mouth_18_broad_open", primitive: "O", w: 0.190, h: 0.112, line: 0.012, corner: 0.016, fullness: 0.95, asymmetry: 0, coarse: "open", loudness: 2),
        .init(id: "mouth_19_tiny_triangle", primitive: "O", w: 0.072, h: 0.068, line: 0.010, corner: 0.006, fullness: 0.8, asymmetry: 0, coarse: "dot", loudness: 1),
        .init(id: "mouth_20_tooth_peek", primitive: "O", w: 0.132, h: 0.072, line: 0.011, corner: 0.012, fullness: 0.85, asymmetry: 0.008, coarse: "tooth", loudness: 1),
        .init(id: "mouth_21_twin_teeth", primitive: "O", w: 0.146, h: 0.090, line: 0.011, corner: 0.012, fullness: 0.9, asymmetry: 0, coarse: "tooth", loudness: 1),
        .init(id: "mouth_22_grin_band", primitive: "O", w: 0.182, h: 0.086, line: 0.012, corner: 0.014, fullness: 0.8, asymmetry: 0, coarse: "tooth", loudness: 2),
        .init(id: "mouth_23_tongue_peek", primitive: "A", w: 0.122, h: 0.082, line: 0.011, corner: 0.012, fullness: 0.8, asymmetry: 0, coarse: "tooth", loudness: 1),
        .init(id: "mouth_24_filled_crescent", primitive: "F", w: 0.166, h: 0.076, line: 0.011, corner: 0.016, fullness: 0.9, asymmetry: 0, coarse: "wide_arc", loudness: 1),
    ]
    static let bodyShapes: [BodyShapeSpec] = [
        .init(id: "puff_mochi", family: "puff", w: 1.04, h: 0.86, cheekY: 0.10, bulge: 0.035, jaw: 0.92, crown: 0.65, base: 0.45, faceY: -0.04, edge: "fluff"),
        .init(id: "puff_bun", family: "puff", w: 0.96, h: 0.90, cheekY: -0.05, bulge: 0.020, jaw: 0.88, crown: 0.80, base: 0.30, faceY: -0.06, edge: "fluff"),
        .init(id: "puff_cumulus", family: "puff", w: 0.94, h: 1.02, cheekY: -0.25, bulge: 0.045, jaw: 0.80, crown: 0.45, base: 0.20, faceY: -0.10, edge: "fluff"),
        .init(id: "puff_dumpling", family: "puff", w: 1.12, h: 0.80, cheekY: 0.25, bulge: 0.050, jaw: 0.97, crown: 0.75, base: 0.65, faceY: -0.02, edge: "fluff"),
        .init(id: "puff_pear", family: "puff", w: 1.00, h: 0.96, cheekY: 0.35, bulge: 0.040, jaw: 0.95, crown: 0.35, base: 0.40, faceY: -0.12, edge: "fluff"),
        .init(id: "orb_pearl", family: "orb", w: 0.98, h: 0.94, cheekY: 0.00, bulge: 0.010, jaw: 0.90, crown: 0.70, base: 0.15, faceY: -0.05, edge: "smooth"),
        .init(id: "orb_moon_egg", family: "orb", w: 0.92, h: 1.04, cheekY: 0.20, bulge: 0.015, jaw: 0.92, crown: 0.40, base: 0.20, faceY: -0.10, edge: "smooth"),
        .init(id: "orb_lantern", family: "orb", w: 0.96, h: 1.00, cheekY: -0.10, bulge: 0.030, jaw: 0.78, crown: 0.60, base: 0.05, faceY: -0.08, edge: "smooth"),
        .init(id: "orb_pebble", family: "orb", w: 1.10, h: 0.82, cheekY: 0.15, bulge: 0.020, jaw: 0.95, crown: 0.85, base: 0.55, faceY: -0.03, edge: "smooth"),
        .init(id: "orb_bell", family: "orb", w: 1.02, h: 0.92, cheekY: -0.30, bulge: 0.035, jaw: 0.84, crown: 0.55, base: 0.10, faceY: -0.07, edge: "smooth"),
        .init(id: "wisp_drop", family: "wisp", w: 0.92, h: 0.96, cheekY: -0.20, bulge: 0.025, jaw: 0.58, crown: 0.55, base: 0, faceY: -0.12, edge: "flame"),
        .init(id: "wisp_flame", family: "wisp", w: 0.88, h: 1.06, cheekY: -0.05, bulge: 0.020, jaw: 0.52, crown: 0.15, base: 0, faceY: -0.06, edge: "flame"),
        .init(id: "wisp_bell", family: "wisp", w: 1.04, h: 0.86, cheekY: -0.35, bulge: 0.040, jaw: 0.82, crown: 0.70, base: 0.05, faceY: -0.10, edge: "smooth"),
        .init(id: "wisp_comma", family: "wisp", w: 0.96, h: 0.94, cheekY: -0.25, bulge: 0.035, jaw: 0.62, crown: 0.60, base: 0, faceY: -0.12, edge: "flame"),
        .init(id: "wisp_lantern", family: "wisp", w: 0.90, h: 1.00, cheekY: -0.15, bulge: 0.015, jaw: 0.66, crown: 0.45, base: 0.10, faceY: -0.09, edge: "smooth"),
        .init(id: "sprite_bud", family: "sprite", w: 0.94, h: 0.92, cheekY: -0.10, bulge: 0.030, jaw: 0.82, crown: 0.50, base: 0.15, faceY: -0.08, edge: "petal"),
        .init(id: "sprite_acorn", family: "sprite", w: 0.90, h: 0.98, cheekY: -0.30, bulge: 0.035, jaw: 0.74, crown: 0.75, base: 0.05, faceY: -0.10, edge: "smooth"),
        .init(id: "sprite_seed", family: "sprite", w: 0.86, h: 1.04, cheekY: 0.05, bulge: 0.015, jaw: 0.76, crown: 0.25, base: 0.10, faceY: -0.12, edge: "smooth"),
        .init(id: "sprite_bellflower", family: "sprite", w: 0.98, h: 0.90, cheekY: -0.20, bulge: 0.025, jaw: 0.88, crown: 0.60, base: 0.05, faceY: -0.08, edge: "petal"),
        .init(id: "sprite_mochi", family: "sprite", w: 1.02, h: 0.84, cheekY: 0.10, bulge: 0.040, jaw: 0.90, crown: 0.65, base: 0.35, faceY: -0.05, edge: "petal"),
        .init(id: "cub_mochi", family: "cub", w: 1.04, h: 0.88, cheekY: 0.05, bulge: 0.035, jaw: 0.90, crown: 0.65, base: 0.55, faceY: -0.06, edge: "fluff"),
        .init(id: "cub_sturdy", family: "cub", w: 1.08, h: 0.92, cheekY: 0.20, bulge: 0.030, jaw: 0.94, crown: 0.70, base: 0.70, faceY: -0.08, edge: "fluff"),
        .init(id: "cub_tall", family: "cub", w: 0.94, h: 1.02, cheekY: -0.15, bulge: 0.025, jaw: 0.82, crown: 0.50, base: 0.45, faceY: -0.12, edge: "fluff"),
        .init(id: "cub_plush", family: "cub", w: 1.12, h: 0.82, cheekY: 0.15, bulge: 0.050, jaw: 0.96, crown: 0.80, base: 0.65, faceY: -0.04, edge: "fluff"),
        .init(id: "cub_pear", family: "cub", w: 1.00, h: 0.98, cheekY: 0.30, bulge: 0.035, jaw: 0.93, crown: 0.40, base: 0.60, faceY: -0.14, edge: "fluff"),
    ]
    static let ramps: [RampSpec] = [
        .init(id: "mosslight", light: "#A2BBAE", mid: "#6FA287", shade: "#596C62", outline: "#2C3F35", belly: "#DEEDE5", accent: "#E9B44C", marking: "#539070"),
        .init(id: "fernshade", light: "#799F8D", mid: "#4F7D67", shade: "#394640", outline: "#2C3F36", belly: "#DEEDE6", accent: "#E88B6A", marking: "#396550"),
        .init(id: "sage_tea", light: "#CBD5CA", mid: "#9DB89A", shade: "#7D8A7C", outline: "#303D2E", belly: "#E0EDDE", accent: "#C96F5A", marking: "#7EAB7A"),
        .init(id: "meadow", light: "#ABC6A0", mid: "#7FB069", shade: "#5F7A53", outline: "#304427", belly: "#E3EDDE", accent: "#F2C14E", marking: "#65A04B"),
        .init(id: "olive_grove", light: "#AAB38E", mid: "#8A9A5B", shade: "#5A6049", outline: "#3B412A", belly: "#E9EDDE", accent: "#D97D54", marking: "#738245"),
        .init(id: "tidepool", light: "#85BBBC", mid: "#4FA3A5", shade: "#406667", outline: "#254646", belly: "#DEECED", accent: "#F0B35E", marking: "#3B898B"),
        .init(id: "deep_tide", light: "#65A2B1", mid: "#3E7C8C", shade: "#2E494F", outline: "#234048", belly: "#DEEAED", accent: "#E98A6D", marking: "#2C6270"),
        .init(id: "lagoon", light: "#92CAC6", mid: "#57B8B2", shade: "#457D7A", outline: "#224947", belly: "#DEEDEC", accent: "#E86A7A", marking: "#3DA49E"),
        .init(id: "sky_milk", light: "#BBD5E5", mid: "#7FB3D5", shade: "#548EB3", outline: "#1D3B4E", belly: "#DEE7ED", accent: "#E9A13B", marking: "#57A0CF"),
        .init(id: "rain_slate", light: "#A1AEC0", mid: "#6C86A8", shade: "#566271", outline: "#2A3441", belly: "#DEE5ED", accent: "#E0B15C", marking: "#506E96"),
        .init(id: "periwinkle", light: "#C7CAE9", mid: "#8B93D8", shade: "#6069B7", outline: "#1D224E", belly: "#DEE0ED", accent: "#F0BE5A", marking: "#646FD1"),
        .init(id: "violet_dusk", light: "#ABA5C7", mid: "#7A6FB0", shade: "#5D577B", outline: "#2D2843", belly: "#E1DEED", accent: "#7FC8A9", marking: "#5D4FA2"),
        .init(id: "plum_jam", light: "#AB8AAA", mid: "#8E5A8C", shade: "#564655", outline: "#3F2C3F", belly: "#EDDEEC", accent: "#E9B44C", marking: "#774475"),
        .init(id: "mulberry", light: "#B791A3", mid: "#A05C7B", shade: "#654B57", outline: "#422934", belly: "#EDDEE5", accent: "#7FB069", marking: "#884664"),
        .init(id: "rosehip", light: "#DAAAB1", mid: "#C96F7B", shade: "#9D4E59", outline: "#4C1F25", belly: "#EDDEE0", accent: "#4FA3A5", marking: "#C34858"),
        .init(id: "coral_sugar", light: "#EABEAE", mid: "#E08A6C", shade: "#C35F3C", outline: "#562615", belly: "#EDE2DE", accent: "#3E7C8C", marking: "#DE6940"),
        .init(id: "clay_pot", light: "#CAA190", mid: "#B87355", shade: "#7C5544", outline: "#492E22", belly: "#EDE3DE", accent: "#7FC8A9", marking: "#A35B3C"),
        .init(id: "peach_lantern", light: "#EFD4C0", mid: "#E5A97E", shade: "#CA814C", outline: "#573014", belly: "#EDE4DE", accent: "#5B7FA6", marking: "#E28F53"),
        .init(id: "apricot", light: "#E8C79C", mid: "#E0A458", shade: "#B87E33", outline: "#583A13", belly: "#EDE6DE", accent: "#6C6FB0", marking: "#DF902B"),
        .init(id: "honeycomb", light: "#E1C185", mid: "#D9A441", shade: "#9F782F", outline: "#574014", belly: "#EDE8DE", accent: "#4F7D67", marking: "#CB9021"),
        .init(id: "buttercup", light: "#F2E4B4", mid: "#E3C565", shade: "#C6A336", outline: "#584813", belly: "#EDE9DE", accent: "#7A6FB0", marking: "#E2B938"),
        .init(id: "cocoa_cream", light: "#B39E93", mid: "#9A7360", shade: "#60534D", outline: "#40322B", belly: "#EDE3DE", accent: "#7FC8A9", marking: "#835C49"),
        .init(id: "sandstone", light: "#D6C5B0", mid: "#C2A078", shade: "#957958", outline: "#483723", belly: "#EDE6DE", accent: "#4FA3A5", marking: "#BA8A52"),
        .init(id: "mint_sorbet", light: "#C6E1D6", mid: "#8FCBB4", shade: "#69A48E", outline: "#24473A", belly: "#DEEDE7", accent: "#D96C7B", marking: "#6AC2A0"),
        .init(id: "cream_paper", light: "#EBE1D1", mid: "#D8BE98", shade: "#B6996E", outline: "#4C3A20", belly: "#EDE7DE", accent: "#B8564F", marking: "#D0AA72"),
        .init(id: "charcoal_plum", light: "#928E98", mid: "#6B6178", shade: "#4B4454", outline: "#29242F", belly: "#E5DEED", accent: "#E9B44C", marking: "#544863"),
        .init(id: "midnight_teal", light: "#6C919A", mid: "#466B74", shade: "#2F4A51", outline: "#1C2E34", belly: "#DEEAED", accent: "#E9A13B", marking: "#31535B"),
        .init(id: "blush_cream", light: "#EFDAD6", mid: "#DDA79B", shade: "#BD7D6F", outline: "#4E261D", belly: "#EDE1DE", accent: "#4F7D67", marking: "#D68674"),
    ]
    static let patterns = ["plain_belly", "muzzle_belly", "face_mask", "cap", "hood", "saddle", "side_patches", "single_patch", "large_spots", "dapple", "speckle_dust", "back_stripes", "chevrons", "scallop_rows", "wave_bands", "ombre", "glyph_scatter", "glyph_arc", "glyph_medallion", "constellation", "forehead_mark", "cheek_swoosh", "tips", "socks", "belly_spots", "ringed_tail"]
    static let textures: [TextureSpec] = [
        .init(id: "gouache", families: ["puff", "orb", "wisp", "sprite", "cub"]),
        .init(id: "watercolour", families: ["puff", "orb", "wisp", "sprite", "cub"]),
        .init(id: "drybrush", families: ["puff", "cub", "sprite"]),
        .init(id: "paper_pulp", families: ["puff", "orb", "sprite"]),
        .init(id: "felt", families: ["puff", "cub"]),
        .init(id: "velvet", families: ["puff", "orb", "wisp", "sprite", "cub"]),
        .init(id: "short_fur", families: ["cub", "puff"]),
        .init(id: "long_tuft", families: ["cub", "puff"]),
        .init(id: "cloud_fluff", families: ["puff", "wisp"]),
        .init(id: "moss", families: ["puff", "cub", "orb"]),
        .init(id: "leaf_vein", families: ["sprite", "puff", "wisp"]),
        .init(id: "bark_fibre", families: ["cub", "orb"]),
        .init(id: "jelly", families: ["wisp", "orb"]),
        .init(id: "bubble_glass", families: ["wisp", "orb"]),
        .init(id: "nacre", families: ["orb", "sprite", "wisp"]),
        .init(id: "crystal", families: ["orb", "sprite", "cub"]),
        .init(id: "pebble", families: ["orb", "cub", "puff"]),
        .init(id: "ceramic", families: ["orb", "cub"]),
        .init(id: "feather", families: ["sprite", "puff"]),
        .init(id: "scale_shingle", families: ["sprite", "orb", "wisp"]),
        .init(id: "frost", families: ["wisp", "puff", "sprite"]),
        .init(id: "sand_grain", families: ["cub", "orb", "puff"]),
    ]

}

// MARK: - Painters (deterministic from trait ids; no Date, no RNG, no blur)

enum MolibooDNAV2Painter {
    static func rect(_ w: Double, _ h: Double, dx: Double = 0, dy: Double = 0) -> CGRect {
        CGRect(x: -w / 2 + dx, y: -h / 2 + dy, width: w, height: h)
    }
    static func ellipse(_ w: Double, _ h: Double, dx: Double = 0, dy: Double = 0) -> Path {
        Path(ellipseIn: rect(w, h, dx: dx, dy: dy))
    }
    static func radial(_ stops: [(Color, Double)], _ c: CGPoint, _ r: Double) -> GraphicsContext.Shading {
        .radialGradient(Gradient(stops: stops.map { .init(color: $0.0, location: $0.1) }),
                        center: c, startRadius: 0, endRadius: CGFloat(max(r, 1)))
    }
    static func line(_ ctx: GraphicsContext, _ a: CGPoint, _ b: CGPoint, _ color: Color, _ width: Double) {
        var p = Path(); p.move(to: a); p.addLine(to: b)
        ctx.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: max(0.8, width), lineCap: .round))
    }
    static func curve(_ ctx: GraphicsContext, _ a: CGPoint, _ c: CGPoint, _ b: CGPoint,
                      _ color: Color, _ width: Double) {
        var p = Path(); p.move(to: a); p.addQuadCurve(to: b, control: c)
        ctx.stroke(p, with: .color(color), style: StrokeStyle(lineWidth: max(0.8, width), lineCap: .round))
    }

    // MARK: Body

    static func bodyPath(_ id: MolibooDNAV2Identity, w: Double, h: Double, u: Double) -> Path {
        let s = id.shape
        var p = Path()
        for i in 0...96 {
            let t = Double(i) / 96 * 2 * Double.pi
            var x = sin(t), y = -cos(t)
            var fx = 1 + s.bulge * 2.2 * exp(-pow((y - s.cheekY) / 0.5, 2))
            if y > 0.2 { fx *= 1 - (1 - s.jaw) * ((y - 0.2) / 0.8) * 0.95 }
            if y < -0.35 { fx *= 0.92 + 0.12 * s.crown + 0.08 * (1 + y) }
            if y > 0.82 { y = 0.82 + (y - 0.82) * (1 - s.base * 0.30) }
            if y < -0.86 { y = -0.86 + (y + 0.86) * (1 - s.crown * 0.18) }
            x *= fx
            if id.family == "wisp", y > 0.45 { x *= max(0.28, 1 - (y - 0.45) * 0.95) }
            let amp: Double = switch s.edge {
            case "fluff": 0.007; case "petal": 0.011; case "flame": y > 0 ? 0.008 : 0.002; default: 0
            }
            let n = s.edge == "petal" ? 7.0 : 9.0
            let scallop = amp * sin(n * t + 1.3) * (y > 0.8 ? 0.3 : 1)
            let pt = CGPoint(x: x * w / 2 + sin(t) * scallop * u,
                             y: y * h / 2 - cos(t) * scallop * u)
            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
        }
        p.closeSubpath()
        return p
    }

    static func drawBody(_ id: MolibooDNAV2Identity, pal: AliveMolibooPalette,
                         w: Double, h: Double, u: Double, in ctx: GraphicsContext) {
        let marking = MolibooRGB(hex: id.ramp.marking) ?? pal.dark
        if id.family == "wisp" { wispTrail(id, pal: pal, h: h, u: u, in: ctx) }
        let path = bodyPath(id, w: w, h: h, u: u)
        // Volumetric multi-stop base fill: directional upper-left key light into rich mid-tone and deep core shadow
        ctx.fill(path, with: radial([
            (pal.light.blended(toward: MolibooRGB(red: 1, green: 0.99, blue: 0.96), amount: 0.28).color, 0),
            (pal.light.color, 0.22),
            (pal.mid.color, 0.58),
            (pal.dark.color, 0.92),
            (pal.outline.color.opacity(0.92), 1.0)
        ], CGPoint(x: -w * 0.20, y: -h * 0.32), w * 0.96))

        var c = ctx; c.clip(to: path)
        // Lower-right ambient shadow + subtle warm ground bounce at the very bottom
        c.fill(Path(rect(w * 1.2, h * 1.2)), with: .linearGradient(
            Gradient(stops: [
                .init(color: .clear, location: 0.48),
                .init(color: pal.dark.color.opacity(0.42), location: 0.88),
                .init(color: pal.belly.color.opacity(0.18), location: 1.0)
            ]),
            startPoint: CGPoint(x: -w * 0.15, y: -h / 2), endPoint: CGPoint(x: w * 0.15, y: h / 2)))

        // Warm subsurface belly & lower-face glow so the figure feels plush and dimensional
        c.fill(ellipse(w * 0.72, h * 0.50, dy: h * 0.20),
               with: radial([
                   (pal.belly.color.opacity(0.32), 0),
                   (pal.light.color.opacity(0.12), 0.55),
                   (.clear, 1)
               ], CGPoint(x: 0, y: h * 0.18), w * 0.42))

        drawPattern(id, pal: pal, marking: marking, w: w, h: h, u: u, in: c)
        drawTexture(id, pal: pal, marking: marking, w: w, h: h, u: u, in: c)

        // Soft chin ambient occlusion implies sculptural head volume over torso
        c.fill(ellipse(w * 0.64, h * 0.18, dy: (0.24 + id.faceDY) * u),
               with: radial([(pal.dark.color.opacity(0.24), 0), (.clear, 1)],
                            CGPoint(x: 0, y: (0.24 + id.faceDY) * u), w * 0.36))
        drawFaceMarking(id, pal: pal, marking: marking, u: u, in: c)
        drawCheeks(id, pal: pal, marking: marking, u: u, in: c)

        // Soft key specular crown bloom + crisp warm ambient rim light along upper contour
        let sheen = ["jelly", "bubble_glass", "nacre", "ceramic"].contains(id.texture) ? 0.32 : 0.16
        c.fill(ellipse(w * 0.44, h * 0.22, dx: -w * 0.18, dy: -h * 0.34),
               with: radial([
                   (Color(red: 1, green: 0.98, blue: 0.93).opacity(sheen), 0),
                   (Color(red: 1, green: 0.97, blue: 0.90).opacity(sheen * 0.35), 0.55),
                   (.clear, 1)
               ], CGPoint(x: -w * 0.18, y: -h * 0.34), w * 0.26))

        // Inner rim highlight (top-left & top-right edge catch) for true 3D separation from backdrop
        c.stroke(path, with: .linearGradient(
            Gradient(stops: [
                .init(color: Color(red: 1, green: 0.98, blue: 0.94).opacity(0.55), location: 0.0),
                .init(color: Color.white.opacity(0.18), location: 0.35),
                .init(color: .clear, location: 0.65)
            ]),
            startPoint: CGPoint(x: -w * 0.45, y: -h * 0.5),
            endPoint: CGPoint(x: w * 0.35, y: h * 0.4)),
            lineWidth: max(2.2, w * 0.024))

        // Soft painterly contour (never a harsh flat cartoon outline)
        ctx.stroke(path, with: .linearGradient(
            Gradient(stops: [
                .init(color: pal.outline.color.opacity(0.22), location: 0.0),
                .init(color: pal.outline.color.opacity(0.52), location: 1.0)
            ]),
            startPoint: CGPoint(x: -w / 2, y: -h / 2), endPoint: CGPoint(x: w / 2, y: h / 2)),
            lineWidth: max(1.1, w * 0.012))
    }

    private static func wispTrail(_ id: MolibooDNAV2Identity, pal: AliveMolibooPalette,
                                  h: Double, u: Double, in ctx: GraphicsContext) {
        // Legless and armless: a soft tapering curl, never feet or flippers.
        var p = Path()
        p.move(to: CGPoint(x: -0.10 * u, y: h / 2 - 0.06 * u))
        p.addQuadCurve(to: CGPoint(x: 0.10 * u, y: h / 2 + 0.20 * u), control: CGPoint(x: -0.08 * u, y: h / 2 + 0.10 * u))
        p.addQuadCurve(to: CGPoint(x: 0.10 * u, y: h / 2 - 0.06 * u), control: CGPoint(x: 0.14 * u, y: h / 2 + 0.06 * u))
        p.closeSubpath()
        ctx.fill(p, with: .color(pal.mid.color.opacity(0.88)))
    }

    private static func belly(_ id: MolibooDNAV2Identity, pal: AliveMolibooPalette,
                              w: Double, h: Double, u: Double, in c: GraphicsContext, spots: Bool = false) {
        if id.family == "wisp" {
            c.fill(ellipse(w * 0.42, h * 0.44, dy: h * 0.22),
                   with: radial([(pal.belly.color.opacity(0.85), 0), (.clear, 1)],
                                CGPoint(x: 0, y: h * 0.22), w * 0.26))
        } else {
            c.fill(ellipse(w * 0.52, h * 0.40, dy: h * 0.38),
                   with: radial([(pal.belly.color.opacity(0.95), 0), (pal.belly.color.opacity(0.8), 0.72), (.clear, 1)],
                                CGPoint(x: 0, y: h * 0.34), w * 0.30))
        }
        if spots {
            for (x, y, r) in [(-0.12, 0.30, 0.045), (0.10, 0.38, 0.055), (-0.02, 0.46, 0.04), (0.16, 0.26, 0.035)] {
                c.fill(ellipse(r * 2 * u, r * 1.6 * u, dx: x * u, dy: y * u),
                       with: .color(pal.dark.color.opacity(0.35)))
            }
        }
    }

    static func glyph(_ motif: String, at p: CGPoint, size s: Double, color: Color, in c: GraphicsContext) {
        var g = c; g.translateBy(x: p.x, y: p.y)
        switch motif {
        case "droplet":
            var path = Path(); path.move(to: CGPoint(x: 0, y: -s / 2))
            path.addCurve(to: CGPoint(x: 0, y: s / 2), control1: CGPoint(x: s * 0.55, y: -s * 0.05),
                          control2: CGPoint(x: s * 0.42, y: s / 2))
            path.addCurve(to: CGPoint(x: 0, y: -s / 2), control1: CGPoint(x: -s * 0.42, y: s / 2),
                          control2: CGPoint(x: -s * 0.55, y: -s * 0.05))
            g.fill(path, with: .color(color))
        case "crescent":
            var path = Path()
            path.addArc(center: .zero, radius: s / 2, startAngle: .degrees(60), endAngle: .degrees(300), clockwise: false)
            path.addQuadCurve(to: CGPoint(x: s * 0.25, y: s * 0.43), control: CGPoint(x: -s * 0.05, y: 0))
            path.closeSubpath(); g.fill(path, with: .color(color))
        case "sprout":
            line(g, CGPoint(x: 0, y: s / 2), CGPoint(x: 0, y: -s * 0.1), color, s * 0.09)
            for side in [-1.0, 1.0] {
                var leaf = g; leaf.translateBy(x: CGFloat(side * s * 0.24), y: CGFloat(-s * 0.22))
                leaf.rotate(by: .degrees(side * -35))
                leaf.fill(ellipse(s * 0.55, s * 0.26), with: .color(color))
            }
        case "ribbon":
            var path = Path(); path.move(to: CGPoint(x: -s * 0.16, y: -s / 2))
            path.addQuadCurve(to: CGPoint(x: -s * 0.16, y: s / 2), control: CGPoint(x: s * 0.25, y: 0))
            path.addLine(to: CGPoint(x: 0, y: s * 0.36)); path.addLine(to: CGPoint(x: s * 0.16, y: s / 2))
            path.addQuadCurve(to: CGPoint(x: s * 0.16, y: -s / 2), control: CGPoint(x: -s * 0.05, y: 0))
            path.closeSubpath(); g.fill(path, with: .color(color))
        case "pebble":
            g.fill(ellipse(s * 0.9, s * 0.72), with: .color(color))
        default: // petal
            var path = Path(); path.move(to: CGPoint(x: 0, y: -s / 2))
            path.addQuadCurve(to: CGPoint(x: 0, y: s / 2), control: CGPoint(x: s * 0.55, y: 0))
            path.addQuadCurve(to: CGPoint(x: 0, y: -s / 2), control: CGPoint(x: -s * 0.55, y: 0))
            g.fill(path, with: .color(color))
        }
    }

    private static func drawPattern(_ id: MolibooDNAV2Identity, pal: AliveMolibooPalette,
                                    marking: MolibooRGB, w: Double, h: Double, u: Double,
                                    in c: GraphicsContext) {
        let m = marking.color, cream = pal.belly.color
        func dots(_ pts: [(Double, Double, Double)], _ color: Color) {
            for (x, y, r) in pts { c.fill(ellipse(r * 2 * u, r * 1.7 * u, dx: x * u, dy: y * u), with: .color(color)) }
        }
        func scatter(_ n: Int, _ seed: Double, _ r: Double) -> [(Double, Double, Double)] {
            var out: [(Double, Double, Double)] = []
            for i in 0..<n {
                let x: Double = sin(Double(i) * seed) * 0.46
                let y: Double = -0.46 + abs(cos(Double(i) * 7.3)) * 0.6
                if abs(x) > 0.27 || y < -0.24 { out.append((x, y, r + Double(i % 3) * r * 0.3)) }
            }
            return out
        }
        func glyphs(_ pts: [(Double, Double)], _ s: Double = 0.09, _ color: Color? = nil) {
            for (x, y) in pts { glyph(id.motif, at: CGPoint(x: x * u, y: y * u), size: s * u, color: color ?? m.opacity(0.8), in: c) }
        }
        switch id.pattern {
        case "plain_belly": belly(id, pal: pal, w: w, h: h, u: u, in: c)
        case "muzzle_belly":
            c.fill(ellipse(0.36 * u, 0.27 * u, dy: (0.16 + id.faceDY) * u), with: .color(cream.opacity(0.95)))
            belly(id, pal: pal, w: w, h: h, u: u, in: c)
        case "face_mask":
            c.fill(ellipse(0.64 * u, 0.52 * u, dy: (0.02 + id.faceDY) * u), with: .color(cream.opacity(0.95)))
        case "cap":
            c.fill(ellipse(w * 1.05, h * 0.52, dy: -h * 0.48), with: .color(m.opacity(0.9)))
            belly(id, pal: pal, w: w, h: h, u: u, in: c)
        case "hood":
            c.fill(ellipse(w * 1.08, h * 0.62, dy: -h * 0.42), with: .color(m.opacity(0.9)))
            for s in [-1.0, 1.0] { c.fill(ellipse(w * 0.30, h * 0.85, dx: s * w * 0.46, dy: h * 0.08), with: .color(m.opacity(0.9))) }
            belly(id, pal: pal, w: w, h: h, u: u, in: c)
        case "saddle":
            c.fill(ellipse(w * 0.95, h * 0.46, dy: -h * 0.40), with: .color(m.opacity(0.75)))
            for s in [-1.0, 1.0] { c.fill(ellipse(w * 0.34, h * 0.34, dx: s * w * 0.42, dy: -h * 0.12), with: .color(m.opacity(0.75))) }
            belly(id, pal: pal, w: w, h: h, u: u, in: c)
        case "side_patches":
            for s in [-1.0, 1.0] { c.fill(ellipse(w * 0.42, h * 0.55, dx: s * w * 0.47, dy: h * 0.12), with: .color(m.opacity(0.85))) }
            belly(id, pal: pal, w: w, h: h, u: u, in: c)
        case "single_patch":
            c.fill(ellipse(w * 0.52, h * 0.58, dx: w * 0.42, dy: -h * 0.08), with: .color(m.opacity(0.9)))
            belly(id, pal: pal, w: w, h: h, u: u, in: c)
        case "large_spots":
            dots([(-0.38, -0.24, 0.10), (0.36, -0.30, 0.085), (-0.42, 0.16, 0.09), (0.40, 0.22, 0.11), (0.05, -0.40, 0.07)], m.opacity(0.85))
            belly(id, pal: pal, w: w, h: h, u: u, in: c)
        case "dapple":
            dots(scatter(16, 2.4, 0.06), pal.light.color.opacity(0.65))
            belly(id, pal: pal, w: w, h: h, u: u, in: c)
        case "speckle_dust":
            dots(scatter(42, 12.9898, 0.013), marking.color.opacity(0.85))
            belly(id, pal: pal, w: w, h: h, u: u, in: c)
        case "back_stripes":
            for i in 0..<4 {
                let y = (-0.42 + Double(i) * 0.13) * u
                for s in [-1.0, 1.0] {
                    curve(c, CGPoint(x: s * 0.16 * u, y: y), CGPoint(x: s * 0.38 * u, y: y - 0.05 * u),
                          CGPoint(x: s * 0.52 * u, y: y + 0.05 * u), m.opacity(0.9), 0.045 * u)
                }
            }
            belly(id, pal: pal, w: w, h: h, u: u, in: c)
        case "chevrons":
            for i in 0..<3 {
                let y = (-0.40 + Double(i) * 0.14) * u
                for s in [-1.0, 1.0] {
                    line(c, CGPoint(x: 0, y: y - 0.05 * u), CGPoint(x: s * 0.34 * u, y: y + 0.06 * u), m.opacity(0.9), 0.04 * u)
                }
            }
            belly(id, pal: pal, w: w, h: h, u: u, in: c)
        case "scallop_rows":
            for row in 0..<3 { for i in -3...3 where abs(i) > 1 || row == 0 {
                c.stroke(ellipse(0.15 * u, 0.12 * u, dx: Double(i) * 0.13 * u, dy: (-0.38 + Double(row) * 0.15) * u),
                         with: .color(m.opacity(0.8)), lineWidth: max(1.2, 0.014 * u))
            } }
            belly(id, pal: pal, w: w, h: h, u: u, in: c)
        case "wave_bands":
            belly(id, pal: pal, w: w, h: h, u: u, in: c)
            for band in [0.30, 0.42] {
                var p = Path()
                for i in 0...24 {
                    let x = -0.52 + Double(i) / 24 * 1.04
                    let pt = CGPoint(x: x * u, y: (band + sin(x * 14) * 0.025) * u)
                    if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
                }
                c.stroke(p, with: .color(m.opacity(0.9)), style: StrokeStyle(lineWidth: 0.045 * u, lineCap: .round))
            }
        case "ombre":
            c.fill(Path(rect(w * 1.2, h * 1.2)), with: .linearGradient(
                Gradient(stops: [.init(color: .clear, location: 0.35), .init(color: pal.dark.color.opacity(0.95), location: 1)]),
                startPoint: CGPoint(x: 0, y: -h / 2), endPoint: CGPoint(x: 0, y: h / 2)))
        case "glyph_scatter":
            glyphs([(-0.40, -0.26), (0.38, -0.32), (-0.44, 0.10), (0.43, 0.16), (-0.34, 0.38), (0.36, 0.42), (0, -0.42)])
            belly(id, pal: pal, w: w, h: h, u: u, in: c)
        case "glyph_arc":
            glyphs((-3...3).map { (Double($0) * 0.13, -0.34 - (1 - pow(Double($0) / 3, 2)) * 0.10) })
            belly(id, pal: pal, w: w, h: h, u: u, in: c)
        case "glyph_medallion":
            belly(id, pal: pal, w: w, h: h, u: u, in: c)
            glyph(id.motif, at: CGPoint(x: 0, y: 0.36 * u), size: 0.20 * u, color: pal.accent.color.opacity(0.95), in: c)
        case "constellation":
            dots(scatter(18, 9.7, 0.015), cream.opacity(0.95))
            glyph(id.motif, at: CGPoint(x: 0.34 * u, y: -0.36 * u), size: 0.10 * u, color: pal.accent.color, in: c)
            belly(id, pal: pal, w: w, h: h, u: u, in: c)
        case "forehead_mark":
            glyph(id.motif, at: CGPoint(x: 0, y: (-0.34 + id.faceDY) * u), size: 0.11 * u, color: pal.accent.color, in: c)
            belly(id, pal: pal, w: w, h: h, u: u, in: c)
        case "cheek_swoosh":
            for s in [-1.0, 1.0] {
                curve(c, CGPoint(x: s * 0.24 * u, y: 0.24 * u), CGPoint(x: s * 0.42 * u, y: 0.16 * u),
                      CGPoint(x: s * 0.52 * u, y: 0.02 * u), m.opacity(0.9), 0.05 * u)
            }
            belly(id, pal: pal, w: w, h: h, u: u, in: c)
        case "tips":
            c.fill(ellipse(w * 0.7, h * 0.3, dy: -h * 0.52), with: .color(pal.accent.color.opacity(0.9)))
            for s in [-1.0, 1.0] { c.fill(ellipse(w * 0.26, h * 0.4, dx: s * w * 0.52, dy: h * 0.34), with: .color(m.opacity(0.9))) }
            belly(id, pal: pal, w: w, h: h, u: u, in: c)
        case "socks":
            c.fill(ellipse(w * 1.1, h * 0.55, dy: h * 0.52), with: .color(cream.opacity(0.96)))
        case "belly_spots": belly(id, pal: pal, w: w, h: h, u: u, in: c, spots: true)
        case "ringed_tail":
            belly(id, pal: pal, w: w, h: h, u: u, in: c)
            for i in 0..<3 {
                c.stroke(ellipse(w * (0.62 - Double(i) * 0.1), h * 0.18, dy: h * (0.34 + Double(i) * 0.10)),
                         with: .color(m.opacity(0.9)), lineWidth: max(1.5, 0.03 * u))
            }
        default: belly(id, pal: pal, w: w, h: h, u: u, in: c)
        }
    }

    private static func drawTexture(_ id: MolibooDNAV2Identity, pal: AliveMolibooPalette,
                                    marking: MolibooRGB, w: Double, h: Double, u: Double,
                                    in c: GraphicsContext) {
        guard u > 60 else { return } // grain is a loupe difference; LOD drops it
        let dark = pal.dark.color, light = pal.light.color
        func pts(_ n: Int, _ seed: Double) -> [(Double, Double)] {
            (0..<n).map { i in (sin(Double(i) * 12.9898 + seed) * 0.48,
                                cos(Double(i) * 7.233 + seed) * 0.44) }
                .filter { pow($0.0 / 0.37, 2) + pow(($0.1 - 0.02) / 0.29, 2) > 1 }
        }
        func strokes(_ n: Int, len: Double, angle: Double, color: Color, width: Double = 0.008, seed: Double = 1) {
            for (x, y) in pts(n, seed) {
                line(c, CGPoint(x: x * u, y: y * u),
                     CGPoint(x: (x + cos(angle) * len) * u, y: (y + sin(angle) * len) * u), color, width * u)
            }
        }
        func grains(_ n: Int, _ r: Double, _ color: Color, seed: Double = 2) {
            for (x, y) in pts(n, seed) { c.fill(ellipse(r * u, r * 0.8 * u, dx: x * u, dy: y * u), with: .color(color)) }
        }
        switch id.texture {
        case "gouache": grains(26, 0.05, light.opacity(0.16))
        case "watercolour":
            grains(14, 0.16, dark.opacity(0.14)); grains(10, 0.10, light.opacity(0.20), seed: 5)
        case "drybrush": strokes(70, len: 0.09, angle: 0.5, color: light.opacity(0.35), width: 0.010)
        case "paper_pulp": grains(90, 0.018, light.opacity(0.5)); grains(50, 0.014, dark.opacity(0.3), seed: 7)
        case "felt": strokes(110, len: 0.035, angle: 1.1, color: dark.opacity(0.28), width: 0.007)
        case "velvet":
            c.fill(ellipse(w * 0.9, h * 0.9, dx: w * 0.18, dy: h * 0.1),
                   with: radial([(dark.opacity(0.35), 0), (.clear, 1)], CGPoint(x: w * 0.18, y: h * 0.1), w * 0.5))
        case "short_fur": strokes(90, len: 0.035, angle: 1.35, color: dark.opacity(0.22), width: 0.007)
        case "long_tuft": strokes(56, len: 0.09, angle: 1.45, color: dark.opacity(0.26), width: 0.009)
        case "cloud_fluff": grains(22, 0.17, light.opacity(0.28))
        case "moss": grains(60, 0.045, dark.opacity(0.35)); grains(24, 0.02, pal.accent.color.opacity(0.55), seed: 9)
        case "leaf_vein":
            for s in [-1.0, 1.0] { for i in 0..<6 {
                let y = -0.38 + Double(i) * 0.15
                curve(c, CGPoint(x: s * 0.06 * u, y: y * u), CGPoint(x: s * 0.30 * u, y: (y - 0.03) * u),
                      CGPoint(x: s * 0.50 * u, y: (y - 0.10) * u), dark.opacity(abs(y) < 0.2 ? 0.12 : 0.4), 0.010 * u)
            } }
        case "bark_fibre": strokes(42, len: 0.13, angle: 1.57, color: dark.opacity(0.28), width: 0.008)
        case "jelly":
            grains(16, 0.035, Color.white.opacity(0.65))
            c.fill(ellipse(w * 0.5, h * 0.4, dy: h * 0.24),
                   with: radial([(pal.belly.color.opacity(0.55), 0), (.clear, 1)], CGPoint(x: 0, y: h * 0.24), w * 0.3))
        case "bubble_glass":
            c.fill(Path(rect(w * 1.2, h * 1.2)), with: .color(Color.white.opacity(0.38)))
            grains(10, 0.05, Color.white.opacity(0.8))
        case "nacre":
            for i in 0..<5 {
                c.fill(ellipse(w * 1.1, h * 0.22, dy: (-0.4 + Double(i) * 0.2) * u),
                       with: .color([pal.accent, pal.light, pal.belly][i % 3].color.opacity(0.22)))
            }
        case "crystal":
            for (a, b) in [((-0.45, -0.2), (-0.1, -0.46)), ((0.45, -0.25), (0.08, -0.46)),
                           ((-0.5, 0.2), (-0.18, 0.44)), ((0.5, 0.15), (0.16, 0.46)), ((-0.45, -0.2), (-0.5, 0.2)), ((0.45, -0.25), (0.5, 0.15))] {
                line(c, CGPoint(x: a.0 * u, y: a.1 * u), CGPoint(x: b.0 * u, y: b.1 * u), light.opacity(0.85), 0.014 * u)
            }
        case "pebble": grains(70, 0.016, dark.opacity(0.45))
            curve(c, CGPoint(x: -0.44 * u, y: 0.34 * u), CGPoint(x: -0.1 * u, y: 0.22 * u),
                  CGPoint(x: 0.3 * u, y: 0.42 * u), light.opacity(0.8), 0.012 * u)
        case "ceramic":
            c.fill(ellipse(w * 1.1, h * 0.20, dy: h * 0.36), with: .color(pal.accent.color.opacity(0.45)))
            grains(36, 0.014, dark.opacity(0.4))
        case "feather", "scale_shingle":
            let rows = id.texture == "feather" ? 4 : 5
            for row in 0..<rows { for i in -4...4 where abs(i) > 1 || row > 2 {
                c.stroke(ellipse(0.14 * u, 0.16 * u, dx: (Double(i) * 0.115 + Double(row % 2) * 0.05) * u,
                                 dy: (-0.36 + Double(row) * 0.18) * u),
                         with: .color(dark.opacity(0.38)), lineWidth: max(1.2, 0.011 * u))
            } }
        case "frost":
            grains(50, 0.02, Color.white.opacity(0.85))
            strokes(30, len: 0.07, angle: -0.7, color: Color.white.opacity(0.6), width: 0.008, seed: 4)
        case "sand_grain": grains(120, 0.015, dark.opacity(0.35)); grains(70, 0.012, light.opacity(0.55), seed: 11)
        default: break
        }
    }

    private static func drawFaceMarking(_ id: MolibooDNAV2Identity, pal: AliveMolibooPalette,
                                        marking: MolibooRGB, u: Double, in c: GraphicsContext) {
        let cream = pal.belly.color, dy = id.faceDY
        switch id.faceMarking {
        case "face_02_cream_muzzle":
            c.fill(ellipse(0.34 * u, 0.24 * u, dy: (0.14 + dy) * u), with: .color(cream.opacity(0.97)))
            if id.family == "cub" { c.fill(ellipse(0.045 * u, 0.032 * u, dy: (0.075 + dy) * u), with: .color(pal.outline.color.opacity(0.85))) }
        case "face_03_cream_heart":
            var p = Path(); p.move(to: CGPoint(x: 0, y: (-0.16 + dy) * u))
            p.addCurve(to: CGPoint(x: 0.31 * u, y: (0.02 + dy) * u), control1: CGPoint(x: 0.10 * u, y: (-0.30 + dy) * u), control2: CGPoint(x: 0.32 * u, y: (-0.26 + dy) * u))
            p.addCurve(to: CGPoint(x: 0, y: (0.30 + dy) * u), control1: CGPoint(x: 0.30 * u, y: (0.20 + dy) * u), control2: CGPoint(x: 0.12 * u, y: (0.28 + dy) * u))
            p.addCurve(to: CGPoint(x: -0.31 * u, y: (0.02 + dy) * u), control1: CGPoint(x: -0.12 * u, y: (0.28 + dy) * u), control2: CGPoint(x: -0.30 * u, y: (0.20 + dy) * u))
            p.addCurve(to: CGPoint(x: 0, y: (-0.16 + dy) * u), control1: CGPoint(x: -0.32 * u, y: (-0.26 + dy) * u), control2: CGPoint(x: -0.10 * u, y: (-0.30 + dy) * u))
            c.fill(p, with: .color(cream.opacity(0.97)))
        case "face_04_chin_bib":
            c.fill(ellipse(0.30 * u, 0.26 * u, dy: (0.36 + dy) * u), with: .color(cream.opacity(0.97)))
        case "face_05_forehead_cap":
            c.fill(ellipse(0.85 * u, 0.42 * u, dy: (-0.42 + dy) * u), with: .color(marking.color.opacity(0.95)))
        case "face_06_forehead_glyph":
            glyph(id.motif, at: CGPoint(x: 0, y: (-0.26 + dy) * u), size: 0.10 * u, color: pal.accent.color, in: c)
        case "face_07_forehead_trio":
            for (x, r) in [(-0.09, 0.014), (0.0, 0.019), (0.09, 0.014)] {
                c.fill(ellipse(r * 2 * u, r * 2 * u, dx: x * u, dy: (-0.25 + dy + abs(x) * 0.2) * u), with: .color(pal.accent.color))
            }
        case "face_08_brow_spots":
            for s in [-1.0, 1.0] { c.fill(ellipse(0.12 * u, 0.06 * u, dx: s * 0.185 * u, dy: (-0.22 + dy) * u), with: .color(cream.opacity(0.9))) }
        case "face_09_constellation":
            let pts = [(-0.20, -0.28), (-0.08, -0.36), (0.04, -0.29), (0.16, -0.38), (0.24, -0.27)]
            for i in 0..<(pts.count - 1) {
                line(c, CGPoint(x: pts[i].0 * u, y: (pts[i].1 + dy) * u), CGPoint(x: pts[i + 1].0 * u, y: (pts[i + 1].1 + dy) * u), cream.opacity(0.6), 0.006 * u)
            }
            for (x, y) in pts { c.fill(ellipse(0.026 * u, 0.026 * u, dx: x * u, dy: (y + dy) * u), with: .color(pal.accent.color)) }
        case "face_10_temple_crescents":
            for s in [-1.0, 1.0] { glyph("crescent", at: CGPoint(x: s * 0.40 * u, y: (-0.02 + dy) * u), size: 0.15 * u, color: marking.color.opacity(0.9), in: c) }
        case "face_11_crown_stripe":
            c.fill(ellipse(0.10 * u, 0.38 * u, dy: (-0.42 + dy) * u), with: .color(marking.color.opacity(0.95)))
        case "face_12_scallop_edge":
            c.fill(ellipse(0.58 * u, 0.47 * u, dy: (0.02 + dy) * u), with: .color(cream.opacity(0.97)))
            for i in 0..<12 {
                let a = Double(i) / 12 * 2 * Double.pi
                c.fill(ellipse(0.09 * u, 0.09 * u, dx: sin(a) * 0.29 * u, dy: (0.02 + dy - cos(a) * 0.235) * u), with: .color(cream.opacity(0.97)))
            }
        default: break
        }
    }

    private static func drawCheeks(_ id: MolibooDNAV2Identity, pal: AliveMolibooPalette,
                                   marking: MolibooRGB, u: Double, in c: GraphicsContext) {
        let baseX = id.family == "wisp" ? 0.275 : 0.315
        let x0 = baseX + (id.mouth.w >= 0.17 ? 0.015 : 0)
        let y0 = 0.135 + id.faceDY
        let blush = pal.blush.color
        func soft(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ a: Double) {
            c.fill(ellipse(w * u, h * u, dx: x * u, dy: y * u),
                   with: radial([(blush.opacity(a), 0), (blush.opacity(a * 0.45), 0.65), (.clear, 1)],
                                CGPoint(x: x * u, y: y * u), w * u * 0.55))
        }
        func both(_ f: (Double) -> Void) { f(-1); f(1) }
        switch id.cheek {
        case "cheek_01_soft_round": both { soft($0 * x0, y0, 0.14, 0.105, 0.62) }
        case "cheek_02_wide_oval": both { soft($0 * x0, y0, 0.19, 0.085, 0.58) }
        case "cheek_03_high_apple": both { soft($0 * x0, y0 - 0.05, 0.115, 0.10, 0.7) }
        case "cheek_04_low_crescent":
            both { s in curve(c, CGPoint(x: s * (x0 - 0.07) * u, y: (y0 + 0.02) * u),
                              CGPoint(x: s * x0 * u, y: (y0 + 0.09) * u),
                              CGPoint(x: s * (x0 + 0.07) * u, y: (y0 + 0.02) * u), blush.opacity(0.75), 0.035 * u) }
        case "cheek_05_two_lobe": both { soft($0 * x0, y0, 0.15, 0.10, 0.6); soft($0 * (x0 - 0.03), y0 - 0.055, 0.09, 0.065, 0.5) }
        case "cheek_06_bridge_band":
            soft(0, y0 - 0.045, 0.72, 0.09, 0.34); both { soft($0 * x0, y0 - 0.03, 0.16, 0.09, 0.62) }
        case "cheek_07_freckle_trio":
            both { s in soft(s * x0, y0, 0.15, 0.09, 0.34)
                for (dx, dy) in [(-0.035, 0.01), (0.0, -0.025), (0.038, 0.012)] {
                    c.fill(ellipse(0.016 * u, 0.016 * u, dx: (s * x0 + dx) * u, dy: (y0 + dy) * u), with: .color(pal.outline.color.opacity(0.75)))
                } }
        case "cheek_08_bridge_freckles":
            for i in -3...3 {
                c.fill(ellipse(0.017 * u, 0.017 * u, dx: Double(i) * 0.075 * u,
                               dy: (y0 - 0.055 + abs(Double(i)) * 0.008) * u), with: .color(pal.outline.color.opacity(0.8)))
            }
            both { soft($0 * x0, y0 + 0.02, 0.13, 0.08, 0.3) }
        case "cheek_09_hatch":
            both { s in soft(s * x0, y0, 0.15, 0.10, 0.3)
                for i in -1...1 {
                    line(c, CGPoint(x: (s * x0 + Double(i) * 0.035 - 0.018) * u, y: (y0 + 0.025) * u),
                         CGPoint(x: (s * x0 + Double(i) * 0.035 + 0.018) * u, y: (y0 - 0.025) * u), blush.opacity(0.9), 0.010 * u)
                } }
        case "cheek_10_beauty_mark":
            both { soft($0 * x0, y0, 0.145, 0.10, 0.55) }
            c.fill(ellipse(0.02 * u, 0.02 * u, dx: (x0 + 0.045) * u, dy: (y0 + 0.045) * u), with: .color(pal.outline.color))
        case "cheek_11_twin_dots":
            both { s in for (dx, r) in [(-0.025, 0.026), (0.03, 0.019)] {
                c.fill(ellipse(r * u, r * u, dx: (s * x0 + dx) * u, dy: y0 * u), with: .color(blush.opacity(0.9))) } }
        case "cheek_12_motif_glyph":
            both { s in soft(s * x0, y0, 0.14, 0.10, 0.28)
                glyph(id.motif, at: CGPoint(x: s * x0 * u, y: y0 * u), size: 0.085 * u, color: pal.accent.color.opacity(0.95), in: c) }
        case "cheek_13_tuft_shade":
            both { s in soft(s * x0, y0, 0.14, 0.10, 0.4)
                for i in -1...1 { c.fill(ellipse(0.075 * u, 0.075 * u, dx: s * (x0 + 0.10) * u, dy: (y0 + Double(i) * 0.07) * u), with: .color(pal.dark.color.opacity(0.35))) } }
        case "cheek_14_under_eye": both { soft($0 * 0.20, y0 - 0.055, 0.15, 0.06, 0.6) }
        case "cheek_15_diffuse": both { soft($0 * x0, y0, 0.23, 0.16, 0.38) }
        case "cheek_16_seed": both { soft($0 * x0, y0, 0.085, 0.07, 0.75) }
        case "cheek_17_stripe_pair":
            both { s in for i in 0..<2 {
                curve(c, CGPoint(x: s * (x0 - 0.045) * u, y: (y0 - 0.02 + Double(i) * 0.045) * u),
                      CGPoint(x: s * x0 * u, y: (y0 + 0.01 + Double(i) * 0.045) * u),
                      CGPoint(x: s * (x0 + 0.05) * u, y: (y0 - 0.03 + Double(i) * 0.045) * u),
                      marking.color.opacity(0.95), 0.016 * u) } }
        default: break // bare: cheek AO only, no pigment
        }
    }

    // MARK: Face

    static func drawEye(_ id: MolibooDNAV2Identity, pal: AliveMolibooPalette, outward: Double,
                        u: Double, in ctx: GraphicsContext) {
        let e = id.eye
        let w = (id.family == "wisp" ? min(e.w, 0.182) : e.w) * u, h = e.h * u
        let inner = CGPoint(x: -outward * w / 2, y: e.innerY * h / 2)
        let outer = CGPoint(x: outward * w / 2, y: e.outerY * h / 2)
        let top = CGPoint(x: outward * e.peakX * w, y: -h / 2)
        let bottom = CGPoint(x: -outward * e.peakX * w / 2, y: h / 2)
        var ap = Path(); ap.move(to: inner)
        ap.addCurve(to: top, control1: CGPoint(x: inner.x + outward * w * 0.08, y: -h / 2 * e.fullTop),
                    control2: CGPoint(x: top.x - outward * w * 0.34 * e.fullTop, y: -h / 2))
        ap.addCurve(to: outer, control1: CGPoint(x: top.x + outward * w * 0.34 * e.fullTop, y: -h / 2),
                    control2: CGPoint(x: outer.x - outward * w * 0.08, y: -h / 2 * e.fullTop))
        ap.addCurve(to: bottom, control1: CGPoint(x: outer.x - outward * w * 0.06, y: h / 2 * e.fullBottom),
                    control2: CGPoint(x: bottom.x + outward * w * 0.36 * e.fullBottom, y: h / 2))
        ap.addCurve(to: inner, control1: CGPoint(x: bottom.x - outward * w * 0.36 * e.fullBottom, y: h / 2),
                    control2: CGPoint(x: inner.x + outward * w * 0.06, y: h / 2 * e.fullBottom))
        let ink = Color(red: 0.05, green: 0.07, blue: 0.11)
        ctx.fill(ap, with: .color(e.sclera == 0 ? ink : Color(red: 1, green: 0.99, blue: 0.96)))
        var c = ctx; c.clip(to: ap)
        let irisD = e.iris * w, irisH = min(h * 0.96, irisD * 1.18)
        let irisCol = pal.iris.blended(toward: MolibooRGB(red: 0.10, green: 0.42, blue: 0.48), amount: 0.35)
        c.fill(ellipse(irisD, irisH, dy: e.irisY * u),
               with: radial([
                   (irisCol.blended(toward: MolibooRGB(red: 0.55, green: 0.92, blue: 0.92), amount: 0.65).color, 0),
                   (irisCol.color, 0.48),
                   (ink, 0.96)
               ], CGPoint(x: 0, y: h * 0.30), irisD * 0.78))
        // Luminous lower-iris crescent reflection for soulful depth
        c.fill(ellipse(irisD * 0.72, irisH * 0.40, dy: e.irisY * u + irisH * 0.24),
               with: radial([
                   (pal.accentLight.color.opacity(0.50), 0),
                   (.clear, 1)
               ], CGPoint(x: 0, y: e.irisY * u + irisH * 0.24), irisD * 0.40))
        // Soft upper-lid ambient shadow across top of eye
        c.fill(Path(rect(w * 1.2, h * 0.42, dy: -h * 0.36)),
               with: .linearGradient(
                   Gradient(colors: [Color.black.opacity(0.28), .clear]),
                   startPoint: CGPoint(x: 0, y: -h * 0.52),
                   endPoint: CGPoint(x: 0, y: -h * 0.14)))
        if e.id.contains("ring_iris") {
            c.stroke(ellipse(irisD, irisH, dy: e.irisY * u), with: .color(ink), lineWidth: max(1.2, 0.010 * u))
        }
        c.fill(ellipse(irisD * e.pupil, irisH * e.pupil * e.pupilAspect, dy: e.irisY * u), with: .color(ink))
        // Lowered lid shape in the being's own colour, never an arc through the eye.
        let lidY = -h / 2 + e.lid * h * 0.78
        var lid = Path(); lid.move(to: CGPoint(x: -w * 0.65, y: -h * 0.75))
        lid.addLine(to: CGPoint(x: w * 0.65, y: -h * 0.75))
        lid.addLine(to: CGPoint(x: w * 0.65, y: lidY - e.lidSag * h * 0.4))
        lid.addQuadCurve(to: CGPoint(x: -w * 0.65, y: lidY - e.lidSag * h * 0.4),
                         control: CGPoint(x: 0, y: lidY + e.lidSag * h))
        lid.closeSubpath()
        c.fill(lid, with: .color(pal.mid.color))
        curve(c, CGPoint(x: -w / 2, y: lidY - e.lidSag * h * 0.35), CGPoint(x: 0, y: lidY + e.lidSag * h * 0.65),
              CGPoint(x: w / 2, y: lidY - e.lidSag * h * 0.35), pal.outline.color.opacity(0.82), e.lidLine * u * 0.72)
        if e.id.contains("hooded") {
            curve(ctx, CGPoint(x: -w * 0.42, y: -h / 2 - 0.018 * u), CGPoint(x: 0, y: -h / 2 - 0.045 * u),
                  CGPoint(x: w * 0.42, y: -h / 2 - 0.018 * u), pal.outline.color.opacity(0.65), 0.008 * u)
        }
        // One light: catchlights always upper-left.
        if e.id.contains("sparkle") {
            var star = Path()
            let cx = -w * 0.14, cy = -h * 0.10, r = w * 0.22
            for i in 0..<8 {
                let a = Double(i) * Double.pi / 4, rr = i % 2 == 0 ? r : r * 0.32
                let pt = CGPoint(x: cx + sin(a) * rr, y: cy - cos(a) * rr)
                if i == 0 { star.move(to: pt) } else { star.addLine(to: pt) }
            }
            star.closeSubpath(); ctx.fill(star, with: .color(.white))
            ctx.fill(ellipse(w * 0.13, w * 0.13, dx: w * 0.20, dy: h * 0.22), with: .color(.white))
            ctx.fill(ellipse(w * 0.09, w * 0.09, dx: w * 0.26, dy: -h * 0.24), with: .color(.white.opacity(0.9)))
        } else {
            ctx.fill(ellipse(w * 0.30, h * 0.26, dx: -w * 0.15, dy: -h * 0.08), with: .color(.white))
            ctx.fill(ellipse(w * 0.13, h * 0.11, dx: w * 0.18, dy: h * 0.24), with: .color(.white.opacity(0.92)))
        }
        switch e.lash {
        case "F1":
            curve(ctx, outer, CGPoint(x: outward * (w / 2 + 0.035 * u), y: outer.y - 0.035 * u),
                  CGPoint(x: outward * (w / 2 + 0.065 * u), y: outer.y - 0.030 * u), pal.outline.color, 0.014 * u)
        case "T2":
            for (fx, len) in [(0.18, 0.040), (0.40, 0.052)] {
                line(ctx, CGPoint(x: outward * fx * w, y: -h * 0.42),
                     CGPoint(x: outward * (fx * w + 0.018 * u), y: -h * 0.42 - len * u), pal.outline.color, 0.012 * u)
            }
        case "B2":
            for fx in [0.05, 0.30] {
                line(ctx, CGPoint(x: outward * fx * w, y: h * 0.46),
                     CGPoint(x: outward * (fx * w + 0.008 * u), y: h * 0.46 + 0.030 * u), pal.outline.color, 0.010 * u)
            }
        default: break
        }
    }

    static func drawMouth(_ id: MolibooDNAV2Identity, pal: AliveMolibooPalette,
                          expression: String, u: Double, in ctx: GraphicsContext) {
        let m = id.mouth
        var mw = m.w, mh = m.h
        if expression == "laugh" { mw = min(0.205, max(0.14, mw * 1.28)); mh = min(0.135, max(0.085, mh * 1.5)) }
        if expression == "sleepy" { mw *= 0.82; mh *= 0.62 }
        let w = mw * u, h = mh * u
        let ink = Color(red: 0.25, green: 0.11, blue: 0.14)
        let tongue = Color(red: 0.96, green: 0.48, blue: 0.54)
        let cream = Color(red: 1, green: 0.97, blue: 0.90)
        func openShape(flatTop: Bool = false) -> Path {
            var p = Path(); p.move(to: CGPoint(x: -w / 2, y: -h * 0.32))
            p.addQuadCurve(to: CGPoint(x: w / 2, y: -h * 0.32 - m.asymmetry * u),
                           control: CGPoint(x: 0, y: flatTop ? -h * 0.36 : -h * 0.10))
            p.addQuadCurve(to: CGPoint(x: -w / 2, y: -h * 0.32), control: CGPoint(x: 0, y: h * 1.05))
            return p
        }
        func interior(_ p: Path, teeth: Int = 0, band: Bool = false) {
            ctx.fill(p, with: .color(ink))
            var c = ctx; c.clip(to: p)
            c.fill(ellipse(w * 0.62, h * 0.7, dy: h * 0.42), with: .color(tongue))
            if band { c.fill(Path(rect(w, h * 0.5, dy: -h * 0.22)), with: .color(cream)) }
            for i in 0..<teeth {
                let x = teeth == 1 ? 0.018 * u : (Double(i) - 0.5) * 0.032 * u
                c.fill(Path(roundedRect: rect(0.026 * u, 0.034 * u, dx: x, dy: -h * 0.24), cornerRadius: 0.008 * u),
                       with: .color(cream))
            }
            ctx.stroke(p, with: .color(pal.outline.color.opacity(0.8)), lineWidth: max(0.8, m.line * u * 0.7))
        }
        func arc() {
            curve(ctx, CGPoint(x: -w / 2, y: -m.corner * u), CGPoint(x: 0, y: h * (0.6 + m.fullness * 0.9)),
                  CGPoint(x: w / 2, y: -(m.corner + m.asymmetry) * u), ink, m.line * u)
        }
        switch m.id {
        case "mouth_05_dot":
            ctx.fill(ellipse(w, h), with: .color(ink))
            ctx.fill(ellipse(0.01 * u, 0.01 * u, dx: -w * 0.15, dy: -h * 0.18), with: .color(.white.opacity(0.85)))
        case "mouth_06_tiny_o", "mouth_07_wonder":
            interior(ellipse(w, h))
        case "mouth_08_cat_omega", "mouth_09_omega_wide":
            for s in [-1.0, 1.0] {
                curve(ctx, CGPoint(x: 0, y: -h * 0.1), CGPoint(x: s * w * 0.25, y: h * 0.95),
                      CGPoint(x: s * w / 2, y: -m.corner * u), ink, m.line * u)
            }
        case "mouth_10_flat_content":
            curve(ctx, CGPoint(x: -w / 2, y: -0.012 * u), CGPoint(x: 0, y: h * 0.5),
                  CGPoint(x: w / 2, y: -0.012 * u), ink, m.line * u)
        case "mouth_11_wavy":
            var p = Path()
            for i in 0...30 {
                let x = -0.5 + Double(i) / 30
                let pt = CGPoint(x: x * w, y: sin(x * 3 * 2 * Double.pi) * h * 0.38)
                if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
            }
            ctx.stroke(p, with: .color(ink), style: StrokeStyle(lineWidth: m.line * u, lineCap: .round))
        case "mouth_13_dimple":
            arc()
            for s in [-1.0, 1.0] { line(ctx, CGPoint(x: s * 0.088 * u, y: -0.02 * u),
                                        CGPoint(x: s * 0.098 * u, y: 0.012 * u), ink, 0.009 * u) }
        case "mouth_14_philtrum":
            arc(); line(ctx, CGPoint(x: 0, y: -0.055 * u), CGPoint(x: 0, y: -0.028 * u), ink.opacity(0.8), 0.009 * u)
        case "mouth_15_heart_lip":
            var p = Path(); p.move(to: CGPoint(x: 0, y: -h * 0.22))
            p.addCurve(to: CGPoint(x: w / 2, y: -h * 0.1), control1: CGPoint(x: w * 0.18, y: -h * 0.55), control2: CGPoint(x: w * 0.45, y: -h * 0.5))
            p.addQuadCurve(to: CGPoint(x: 0, y: h * 0.55), control: CGPoint(x: w * 0.3, y: h * 0.5))
            p.addQuadCurve(to: CGPoint(x: -w / 2, y: -h * 0.1), control: CGPoint(x: -w * 0.3, y: h * 0.5))
            p.addCurve(to: CGPoint(x: 0, y: -h * 0.22), control1: CGPoint(x: -w * 0.45, y: -h * 0.5), control2: CGPoint(x: -w * 0.18, y: -h * 0.55))
            ctx.fill(p, with: .color(Color(red: 0.78, green: 0.36, blue: 0.42)))
        case "mouth_16_lower_lip":
            arc()
            curve(ctx, CGPoint(x: -0.032 * u, y: 0.055 * u), CGPoint(x: 0, y: 0.085 * u),
                  CGPoint(x: 0.032 * u, y: 0.055 * u), tongue.opacity(0.85), 0.010 * u)
        case "mouth_17_open_d": interior(openShape(flatTop: true))
        case "mouth_18_broad_open": interior(openShape())
        case "mouth_19_tiny_triangle":
            var p = Path(); p.move(to: CGPoint(x: -w / 2, y: -h * 0.3))
            p.addLine(to: CGPoint(x: w / 2, y: -h * 0.3)); p.addQuadCurve(to: CGPoint(x: 0, y: h * 0.6), control: CGPoint(x: w * 0.2, y: h * 0.3))
            p.addQuadCurve(to: CGPoint(x: -w / 2, y: -h * 0.3), control: CGPoint(x: -w * 0.2, y: h * 0.3))
            interior(p)
        case "mouth_20_tooth_peek": interior(openShape(), teeth: 1)
        case "mouth_21_twin_teeth": interior(openShape(), teeth: 2)
        case "mouth_22_grin_band": interior(openShape(), band: true)
        case "mouth_23_tongue_peek":
            ctx.fill(ellipse(0.046 * u, 0.055 * u, dy: 0.045 * u), with: .color(tongue))
            arc()
        case "mouth_24_filled_crescent":
            var p = Path(); p.move(to: CGPoint(x: -w / 2, y: -h * 0.3))
            p.addQuadCurve(to: CGPoint(x: w / 2, y: -h * 0.3), control: CGPoint(x: 0, y: h * 0.15))
            p.addQuadCurve(to: CGPoint(x: -w / 2, y: -h * 0.3), control: CGPoint(x: 0, y: h * 1.15))
            ctx.fill(p, with: .color(ink))
        default:
            if expression == "laugh" { interior(openShape()) } else { arc() }
        }
    }

    static func drawBrow(_ id: MolibooDNAV2Identity, pal: AliveMolibooPalette, outward: Double,
                         u: Double, in ctx: GraphicsContext) {
        let col = pal.outline.color.opacity(0.9)
        func arc(len: Double, rise: Double, t: Double, dy: Double = 0, peak: Double = 0) {
            curve(ctx, CGPoint(x: -len * u / 2, y: dy * u), CGPoint(x: outward * peak * u, y: (dy - rise * 2) * u),
                  CGPoint(x: len * u / 2, y: dy * u), col, t * u)
        }
        switch id.brow {
        case "brow_01_short_dash": arc(len: 0.085, rise: 0.008, t: 0.015)
        case "brow_02_long_arc": arc(len: 0.165, rise: 0.034, t: 0.012)
        case "brow_03_comma": arc(len: 0.11, rise: 0.02, t: 0.019)
        case "brow_04_level": arc(len: 0.14, rise: 0.004, t: 0.013)
        case "brow_05_peaked": arc(len: 0.145, rise: 0.042, t: 0.012, peak: 0.035)
        case "brow_06_high_arc": arc(len: 0.13, rise: 0.048, t: 0.011, dy: -0.03)
        case "brow_07_low_soft": arc(len: 0.135, rise: 0.014, t: 0.014, dy: 0.025)
        case "brow_08_tapered_flick":
            curve(ctx, CGPoint(x: -outward * 0.07 * u, y: 0.01 * u), CGPoint(x: 0, y: -0.035 * u),
                  CGPoint(x: outward * 0.09 * u, y: -0.035 * u), col, 0.013 * u)
        case "brow_09_dot_brow":
            for (x, r) in [(-0.03, 0.026), (0.03, 0.02)] {
                ctx.fill(ellipse(r * u, r * u, dx: x * u, dy: -0.01 * u), with: .color(col))
            }
        default:
            arc(len: 0.08, rise: 0.016, t: 0.011, dy: -0.018); arc(len: 0.07, rise: 0.012, t: 0.011, dy: 0.012)
        }
    }

    /// Orb fins, not paws: puff and orb must never be the same render.
    static func drawFin(pal: AliveMolibooPalette, w: Double, h: Double, in ctx: GraphicsContext) {
        for (dy, s) in [(-0.18, 1.0), (0.28, 0.72)] {
            var p = Path(); p.move(to: CGPoint(x: 0, y: h * dy - h * 0.42 * s))
            p.addQuadCurve(to: CGPoint(x: 0, y: h * dy + h * 0.42 * s), control: CGPoint(x: w * 0.85 * s, y: h * dy))
            p.addQuadCurve(to: CGPoint(x: 0, y: h * dy - h * 0.42 * s), control: CGPoint(x: -w * 0.35 * s, y: h * dy))
            ctx.fill(p, with: .color(pal.accent.blended(toward: pal.light, amount: 0.35).color.opacity(0.85)))
            ctx.stroke(p, with: .color(pal.outline.color.opacity(0.55)), lineWidth: max(1, w * 0.04))
        }
    }
}
