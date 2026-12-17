import Foundation

// MARK: - P9 Stage 1: camera effects (2D effect pack + Forge effect SDK)
//
// One record covers everything the camera can apply: a built-in colour
// filter, a built-in face effect (Vision-tracked), a beauty / portrait /
// green-screen mode, or a server effect driven by its spec — the exact
// spec format the registry serves (see CameraEffectSDK and the P9 server
// PR, migration 154). Stage 2 (spec version 2) adds the tracking
// section: ARKit face / world anchors, person segmentation and
// blendshape triggers, plus the capability list the browser badges and
// gates on (see CameraAREffects).
//
// The built-in pack is the existing StoryFilter looks plus the existing
// StoryCameraEffect modes, unified so the browser, the camera and the
// still editor all speak one type. Server effects arrive through
// EffectsRepository and are merged in by id; the camera never blocks on
// the network — offline, the built-in pack is the whole browser.
//
// A server effect's id is its registry effectId (a UUID). The browser
// dedupes on title as well as id, so a built-in stand-in for a seeded
// server effect (Golden Hour, Midnight) steps aside once the server
// list arrives instead of showing twice.

/// What an effect does to the frame.
enum CameraEffectKind: String, CaseIterable, Codable, Hashable, Sendable {
    case filter
    case face
    case beauty
    case portrait
    case greenScreen

    var title: String {
        switch self {
        case .filter: "Filter"
        case .face: "Face effect"
        case .beauty: "Smooth"
        case .portrait: "Portrait"
        case .greenScreen: "Backdrop"
        }
    }
}

/// Browser sections. Order is the browser order. Server categories map
/// onto these: vintage and mood read as colour, portrait as face,
/// seasonal as fun.
enum CameraEffectCategory: String, CaseIterable, Codable, Hashable, Sendable {
    case colour
    case mono
    case light
    case face
    case fun
    case modula

    var title: String {
        switch self {
        case .colour: "Colour"
        case .mono: "Mono"
        case .light: "Light"
        case .face: "Face"
        case .fun: "Fun"
        case .modula: "Modula"
        }
    }

    /// Map a registry category string onto a browser section.
    static func fromServer(_ raw: String?) -> CameraEffectCategory {
        switch raw {
        case "mono": .mono
        case "light": .light
        case "portrait": .face
        case "seasonal", "fun": .fun
        default: .colour
        }
    }
}

/// Where the effect came from. Server "modula" effects (the seeded
/// first-party pack) read as Modula; server "forge" effects read as
/// Forge. The client never executes an effect whose spec fails
/// validation.
enum CameraEffectSource: String, Codable, Hashable, Sendable {
    case builtIn
    case forge

    var title: String {
        switch self {
        case .builtIn: "Modula"
        case .forge: "Forge"
        }
    }
}

/// One op of an effect spec: a closed set of named colour adjustments
/// with a bounded value, or an asset step (LUT / overlay / frame) that
/// references an https asset. Asset steps are validated but not
/// rendered in Stage 1 (see CameraEffectSpecRenderer).
enum CameraEffectSpecOp: String, CaseIterable, Codable, Hashable, Sendable {
    case brightness
    case contrast
    case saturation
    case exposure
    case temperature
    case tint
    case highlights
    case shadows
    case fade
    case vignette
    case grain
    case sharpen
    case blur
    case lut
    case overlay
    case frame

    var isAdjustment: Bool {
        switch self {
        case .lut, .overlay, .frame: false
        default: true
        }
    }

    var isAsset: Bool { !isAdjustment }

    /// Allowed value range for adjustment ops (the server contract).
    var range: ClosedRange<Double>? {
        switch self {
        case .brightness, .contrast, .saturation, .exposure, .temperature, .tint, .highlights, .shadows:
            -1...1
        case .fade, .vignette, .grain, .sharpen:
            0...1
        case .blur:
            0...20
        case .lut, .overlay, .frame:
            nil
        }
    }
}

/// An overlay blend mode, per the server contract.
enum CameraEffectOverlayBlend: String, Codable, Hashable, Sendable {
    case normal
    case multiply
    case screen
    case overlay
}

/// A step value: a literal number, or a reference to a declared
/// parameter ({"$param": "id"}), resolved to the parameter's default.
struct CameraEffectSpecValue: Codable, Hashable, Sendable {
    var number: Double?
    var param: String?

    init(_ number: Double) {
        self.number = number
        self.param = nil
    }

    init(param: String) {
        self.number = nil
        self.param = param
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let number = try? container.decode(Double.self) {
            self.number = number
            self.param = nil
        } else {
            let keyed = try container.decode([String: String].self)
            guard let id = keyed["$param"] else {
                throw DecodingError.dataCorruptedError(
                    in: container, debugDescription: "step value must be a number or {\"$param\": \"<id>\"}")
            }
            self.number = nil
            self.param = id
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        if let number {
            try container.encode(number)
        } else if let param {
            try container.encode(["$param": param])
        } else {
            try container.encodeNil()
        }
    }

    /// Resolve against the spec's declared parameters. An unresolvable
    /// reference (the server rejects these, so this is defence in depth)
    /// resolves to 0.
    func resolve(in spec: CameraEffectSpec) -> Double {
        if let number { return number }
        if let param, let declared = spec.parameters.first(where: { $0.id == param }) {
            return declared.defaultValue
        }
        return 0
    }
}

/// A declared adjustable parameter, per the server contract.
struct CameraEffectSpecParameter: Codable, Hashable, Sendable {
    var id: String
    var label: String
    var min: Double
    var max: Double
    var defaultValue: Double
    var step: Double?

    enum CodingKeys: String, CodingKey {
        case id, label, min, max, step
        case defaultValue = "default"
    }
}

/// One step of an effect spec. Adjustment steps carry a value; asset
/// steps carry an https asset URL (and, for LUT / overlay, an intensity
/// or opacity and a blend mode).
struct CameraEffectSpecStep: Codable, Hashable, Sendable {
    var op: CameraEffectSpecOp
    var value: CameraEffectSpecValue?
    var assetUrl: String?
    var intensity: CameraEffectSpecValue?
    var blend: CameraEffectOverlayBlend?
    var opacity: CameraEffectSpecValue?

    init(
        op: CameraEffectSpecOp,
        value: CameraEffectSpecValue? = nil,
        assetUrl: String? = nil,
        intensity: CameraEffectSpecValue? = nil,
        blend: CameraEffectOverlayBlend? = nil,
        opacity: CameraEffectSpecValue? = nil
    ) {
        self.op = op
        self.value = value
        self.assetUrl = assetUrl
        self.intensity = intensity
        self.blend = blend
        self.opacity = opacity
    }
}

// MARK: - Stage 2 tracking (spec version 2)

/// A device capability a Stage 2 effect can require. The registry
/// serves the same list per effect (derived server-side from the
/// tracking section); the client re-derives it from the spec and hides
/// effects the current device cannot run.
enum CameraEffectCapability: String, CaseIterable, Codable, Hashable, Sendable {
    case face
    case world
    case segmentation

    /// Browser badge text (en-GB).
    var badgeTitle: String {
        switch self {
        case .face: "AR Face"
        case .world: "AR World"
        case .segmentation: "Background"
        }
    }

    /// Plain-language capability name (en-GB).
    var title: String {
        switch self {
        case .face: "Face tracking"
        case .world: "World tracking"
        case .segmentation: "Background effects"
        }
    }
}

/// The closed blendshape set a tracking effect may read or trigger on.
/// Values are computed on-device per frame and discarded — never
/// stored, never sent, never logged (the Stage 2 face-data rule).
enum CameraEffectBlendshape: String, CaseIterable, Codable, Hashable, Sendable {
    case mouthOpen
    case eyeBlinkLeft
    case eyeBlinkRight
    case smile
    case browInnerUp
    case cheekPuff
    case tongueOut
}

/// One 3D prop anchored to the face or the world. The model is a
/// self-contained glTF binary (.glb) fetched over https; sizeBytes is
/// the declared size the server capped at validation time, and the
/// loader re-checks the real bytes before the model is used.
struct CameraEffectTrackingAnchor: Codable, Hashable, Sendable {
    enum Attach: String, Codable, Hashable, Sendable {
        case face
        case world
    }

    var id: String
    var attach: Attach
    var model: String
    var sizeBytes: Int
    var scale: Double?
}

/// A blendshape trigger: when the named blendshape crosses the
/// threshold, the referenced anchor is shown, hidden or toggled.
struct CameraEffectTrackingTrigger: Codable, Hashable, Sendable {
    enum Mode: String, Codable, Hashable, Sendable {
        case show
        case hide
        case toggle
    }

    var id: String
    var blendshape: CameraEffectBlendshape
    var threshold: Double
    var anchorId: String
    var mode: Mode
}

/// The Stage 2 tracking section of a spec. Every field is optional;
/// an effect declares only what it uses. Face data itself never
/// appears here — the section declares which on-device signals the
/// effect reads, and the values are discarded per frame.
struct CameraEffectTracking: Codable, Hashable, Sendable {
    struct Face: Codable, Hashable, Sendable {
        var landmarks: Bool?
        var blendshapes: [CameraEffectBlendshape]?
    }

    struct World: Codable, Hashable, Sendable {
        enum Plane: String, Codable, Hashable, Sendable {
            case horizontal
            case vertical
        }

        enum Occlusion: String, Codable, Hashable, Sendable {
            case off = "none"
            case depthIfAvailable = "depth-if-available"
        }

        var planes: [Plane]?
        var occlusion: Occlusion?
    }

    struct Segmentation: Codable, Hashable, Sendable {
        enum Background: String, Codable, Hashable, Sendable {
            case blur
            case replace
        }

        var background: Background
        var assetUrl: String?
        var assetSizeBytes: Int?
    }

    var face: Face?
    var anchors: [CameraEffectTrackingAnchor]?
    var world: World?
    var segmentation: Segmentation?
    var triggers: [CameraEffectTrackingTrigger]?
}

/// The effect spec: the registry's effect format, versions 1 and 2.
/// Pure data — a pipeline of colour adjustments plus optional LUT /
/// overlay / frame asset references, and (v2) an optional tracking
/// section. No scripts, no downloaded code, no custom kernels;
/// anything outside the closed sets is rejected by
/// CameraEffectSDK.validate, on the server and again on the client.
struct CameraEffectSpec: Codable, Hashable, Sendable {
    var version: Int
    var steps: [CameraEffectSpecStep]
    /// Most specs declare no parameters, so the key may be absent.
    /// Synthesized Codable does NOT use a property default for a
    /// non-optional (it still throws keyNotFound), so the decoder
    /// below supplies the empty list explicitly. Without it every
    /// server/built-in spec without "parameters" was undecodable.
    var parameters: [CameraEffectSpecParameter] = []
    /// Stage 2 only (spec version 2); absent on every v1 spec.
    var tracking: CameraEffectTracking? = nil

    init(version: Int = CameraEffectSDK.specVersion, steps: [CameraEffectSpecStep], parameters: [CameraEffectSpecParameter] = [], tracking: CameraEffectTracking? = nil) {
        self.version = version
        self.steps = steps
        self.parameters = parameters
        self.tracking = tracking
    }

    private enum CodingKeys: String, CodingKey { case version, steps, parameters, tracking }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decode(Int.self, forKey: .version)
        steps = try container.decode([CameraEffectSpecStep].self, forKey: .steps)
        parameters = try container.decodeIfPresent([CameraEffectSpecParameter].self, forKey: .parameters) ?? []
        tracking = try container.decodeIfPresent(CameraEffectTracking.self, forKey: .tracking)
    }

    /// Capabilities this spec requires, derived from the tracking
    /// section (mirrors the server's deriveEffectCapabilities).
    var capabilities: [CameraEffectCapability] {
        guard version == 2, let tracking else { return [] }
        var required: [CameraEffectCapability] = []
        if tracking.face != nil { required.append(.face) }
        if tracking.world != nil { required.append(.world) }
        if tracking.segmentation != nil { required.append(.segmentation) }
        for anchor in tracking.anchors ?? [] {
            let capability: CameraEffectCapability = anchor.attach == .face ? .face : .world
            if !required.contains(capability) { required.append(capability) }
        }
        return CameraEffectCapability.allCases.filter { required.contains($0) }
    }

    /// Anchors render through the ARKit session path (an ARSCNView
    /// whose snapshot is the captured photo), not the frame pipeline.
    var hasAnchors: Bool { !(tracking?.anchors ?? []).isEmpty }

    var hasTracking: Bool { tracking != nil }

    /// Steps the Stage 1 renderer can draw (all adjustment ops).
    /// Asset steps (LUT / overlay / frame) are validated but skipped
    /// until their asset pipeline lands.
    var renderableSteps: [CameraEffectSpecStep] {
        steps.filter { $0.op.isAdjustment }
    }

    var hasRenderableSteps: Bool { !renderableSteps.isEmpty }

    var hasAssetSteps: Bool { steps.contains { $0.op.isAsset } }

    /// Resolve every adjustment step's value against the parameters.
    func resolvedValue(for step: CameraEffectSpecStep) -> Double {
        step.value?.resolve(in: self) ?? 0
    }
}

/// One effect, built-in or server. Built-ins carry a filterID and/or a
/// StoryCameraEffect; server effects carry a validated spec. A server
/// effect's id is its registry effectId; its slug is the human-readable
/// handle (the detail route accepts either).
struct CameraEffect: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    /// Nil for Modula built-ins; the author handle otherwise.
    let author: String?
    let kind: CameraEffectKind
    let category: CameraEffectCategory
    let source: CameraEffectSource
    let systemImage: String
    /// Face overlay glyph (built-in face effects only).
    let glyph: String?
    /// Built-in StoryFilter id (colour filters). Nil for face-only effects.
    let filterID: String?
    /// Built-in camera mode (beauty / portrait / green-screen / face).
    /// Nil for pure filters and for server effects.
    let cameraEffect: StoryCameraEffect?
    /// Validated registry spec. Nil for built-ins (except the
    /// spec-driven local looks below).
    let spec: CameraEffectSpec?
    /// Registry effectId when this came from the server; nil for local
    /// built-ins. Drives favourite / apply calls.
    let serverID: String?
    /// Registry slug, when known.
    let slug: String?
    /// Raw registry kind (filter / lut / overlay / frame), when known.
    /// The tile shows it as a badge for asset kinds.
    let serverKind: String?
    /// Registry description, when known.
    let description: String?
    /// Registry spec version (1 or 2), when known.
    let specVersion: Int?
    /// Registry-declared capabilities (Stage 2), when known. The spec
    /// derivation wins when a spec is present; this covers the badge
    /// and gating if a future registry row omits the spec.
    let serverCapabilities: [CameraEffectCapability]
    /// Whether the server featured this effect.
    let featured: Bool
    /// Authored default strength, 0...1.
    let defaultIntensity: Double

    init(
        id: String,
        title: String,
        author: String? = nil,
        kind: CameraEffectKind,
        category: CameraEffectCategory,
        source: CameraEffectSource,
        systemImage: String,
        glyph: String? = nil,
        filterID: String? = nil,
        cameraEffect: StoryCameraEffect? = nil,
        spec: CameraEffectSpec? = nil,
        serverID: String? = nil,
        slug: String? = nil,
        serverKind: String? = nil,
        description: String? = nil,
        specVersion: Int? = nil,
        serverCapabilities: [CameraEffectCapability] = [],
        featured: Bool = false,
        defaultIntensity: Double = 1
    ) {
        self.id = id
        self.title = title
        self.author = author
        self.kind = kind
        self.category = category
        self.source = source
        self.systemImage = systemImage
        self.glyph = glyph
        self.filterID = filterID
        self.cameraEffect = cameraEffect
        self.spec = spec
        self.serverID = serverID
        self.slug = slug
        self.serverKind = serverKind
        self.description = description
        self.specVersion = specVersion
        self.serverCapabilities = serverCapabilities
        self.featured = featured
        self.defaultIntensity = defaultIntensity
    }

    var isOriginal: Bool { id == CameraEffect.none.id }
    var isForge: Bool { source == .forge }
    var isServerEffect: Bool { serverID != nil }
    /// Capabilities this effect needs on the device: derived from the
    /// spec when one is present (the client re-validates the spec, so
    /// this is the trustworthy source), else the registry's list.
    var requiredCapabilities: [CameraEffectCapability] {
        if let spec { return spec.capabilities }
        return serverCapabilities
    }

    /// True when the effect carries 3D anchors and runs through the
    /// ARKit session path instead of the frame pipeline.
    var usesARSession: Bool { spec?.hasAnchors ?? false }

    /// True when the effect declares any Stage 2 tracking.
    var hasTracking: Bool { spec?.hasTracking ?? false }
    /// The registry has no face effects in Stage 1, so this is only
    /// ever true for a future spec extension. The engine keeps the
    /// face-tracking override ready for it.
    var isForgeFace: Bool { isForge && kind == .face }
    /// Glyph the camera draws over detected faces, if this effect has one.
    var faceOverlayGlyph: String? { glyph }
    /// True only when selecting this effect really changes the
    /// captured photo. An asset step (LUT / overlay / frame) has
    /// no renderer yet, so a spec declaring one would preview
    /// and capture less than it promises; a spec with no
    /// adjustment, anchor or segmentation work would change
    /// nothing at all. Neither is offered in the camera.
    var rendersInCamera: Bool {
        if isOriginal || cameraEffect != nil || filterID != nil { return true }
        if isForgeFace, glyph != nil { return true }
        guard let spec, !spec.hasAssetSteps else { return false }
        return spec.hasRenderableSteps || spec.hasAnchors || spec.tracking?.segmentation != nil
    }

    /// True when the tile cannot show a rendered thumbnail (an asset-only
    /// server spec) and should show a glyph instead.
    var showsGlyphTile: Bool {
        switch kind {
        case .face, .beauty, .portrait, .greenScreen:
            return true
        case .filter:
            if let spec { return !spec.hasRenderableSteps }
            return false
        }
    }

    static let none = CameraEffect(
        id: "none",
        title: "Original",
        kind: .filter,
        category: .colour,
        source: .builtIn,
        systemImage: "circle",
        filterID: "none"
    )

    /// The whole built-in pack: every StoryFilter look, every
    /// StoryCameraEffect mode, plus four spec-driven looks that dogfood
    /// the registry format (Golden Hour and Midnight mirror the seeded
    /// server specs exactly, so they render identically offline and on;
    /// Frost and Pop are local-only).
    static func builtInPack() -> [CameraEffect] {
        var pack: [CameraEffect] = [.none]
        for filter in StoryFilter.catalog where filter.id != "none" {
            pack.append(CameraEffect(
                id: "filter-\(filter.id)",
                title: filter.title,
                kind: .filter,
                category: category(forFilterID: filter.id),
                source: .builtIn,
                systemImage: filter.systemImage,
                filterID: filter.id
            ))
        }
        for look in CameraEffectSpec.builtInLooks {
            pack.append(CameraEffect(
                id: look.id,
                title: look.name,
                kind: .filter,
                category: look.category,
                source: .builtIn,
                systemImage: "wand.and.stars",
                spec: look.spec
            ))
        }
        for mode in StoryCameraEffect.allCases where mode != .none {
            pack.append(CameraEffect(
                id: "mode-\(mode.rawValue)",
                title: mode.title,
                kind: kind(forCameraEffect: mode),
                category: .face,
                source: .builtIn,
                systemImage: systemImage(forCameraEffect: mode),
                glyph: mode == .moliboo ? nil : modeGlyph(forCameraEffect: mode),
                cameraEffect: mode
            ))
        }
        return pack
    }

    static func category(forFilterID id: String) -> CameraEffectCategory {
        switch id {
        case "mono", "noir", "bw": .mono
        case "bloom", "vignette", "dreamy", "soft-light": .light
        case "dither": .fun
        default: .colour
        }
    }

    static func kind(forCameraEffect mode: StoryCameraEffect) -> CameraEffectKind {
        switch mode {
        case .beauty: .beauty
        case .portrait: .portrait
        case .greenScreen: .greenScreen
        default: .face
        }
    }

    static func systemImage(forCameraEffect mode: StoryCameraEffect) -> String {
        switch mode {
        case .beauty: "sparkles"
        case .portrait: "person.fill"
        case .greenScreen: "photo"
        case .glasses: "eyeglasses"
        case .crown: "crown.fill"
        case .bear: "pawprint.fill"
        case .hearts: "heart.fill"
        case .moliboo: "bubbles.and.sparkles"
        case .none: "circle"
        }
    }

    static func modeGlyph(forCameraEffect mode: StoryCameraEffect) -> String? {
        switch mode {
        case .glasses: "🕶️"
        case .crown: "👑"
        case .bear: "🐻"
        case .hearts: "💕"
        case .beauty: "✨"
        case .portrait: "🌫️"
        case .greenScreen: "🏝️"
        case .moliboo: nil
        case .none: nil
        }
    }
}

// MARK: - Built-in spec looks (the registry format, dogfooded)

extension CameraEffectSpec {
    /// A local spec look: id, display name, category and spec. Golden
    /// Hour and Midnight copy the seeded server specs step for step.
    struct BuiltInLook {
        let id: String
        let name: String
        let category: CameraEffectCategory
        let spec: CameraEffectSpec
    }

    static var builtInLooks: [BuiltInLook] {
        [
            BuiltInLook(
                id: "local-golden-hour",
                name: "Golden Hour",
                category: .colour,
                spec: CameraEffectSpec(steps: [
                    CameraEffectSpecStep(op: .temperature, value: CameraEffectSpecValue(0.35)),
                    CameraEffectSpecStep(op: .saturation, value: CameraEffectSpecValue(0.12)),
                    CameraEffectSpecStep(op: .vignette, value: CameraEffectSpecValue(0.15)),
                    CameraEffectSpecStep(op: .fade, value: CameraEffectSpecValue(0.05)),
                ])
            ),
            BuiltInLook(
                id: "local-midnight",
                name: "Midnight",
                category: .colour,
                spec: CameraEffectSpec(steps: [
                    CameraEffectSpecStep(op: .brightness, value: CameraEffectSpecValue(-0.15)),
                    CameraEffectSpecStep(op: .contrast, value: CameraEffectSpecValue(0.2)),
                    CameraEffectSpecStep(op: .temperature, value: CameraEffectSpecValue(-0.2)),
                    CameraEffectSpecStep(op: .vignette, value: CameraEffectSpecValue(0.4)),
                ])
            ),
            BuiltInLook(
                id: "local-frost",
                name: "Frost",
                category: .colour,
                spec: CameraEffectSpec(steps: [
                    CameraEffectSpecStep(op: .saturation, value: CameraEffectSpecValue(-0.25)),
                    CameraEffectSpecStep(op: .brightness, value: CameraEffectSpecValue(0.04)),
                    CameraEffectSpecStep(op: .temperature, value: CameraEffectSpecValue(-0.15)),
                ])
            ),
            BuiltInLook(
                id: "local-pop",
                name: "Pop",
                category: .colour,
                spec: CameraEffectSpec(steps: [
                    CameraEffectSpecStep(op: .saturation, value: CameraEffectSpecValue(0.5)),
                    CameraEffectSpecStep(op: .contrast, value: CameraEffectSpecValue(0.25)),
                ])
            ),
        ]
    }
}
